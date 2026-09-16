import { createInterface } from "node:readline";
import { randomUUID } from "node:crypto";
import { CoreAgent, type JSONValue, type CoreModel } from "./core-agent.js";

const pending = new Map<
  string,
  {
    resolve: (v: JSONValue) => void;
    reject: (e: Error) => void;
    cleanup: () => void;
  }
>();
let agent: CoreAgent | undefined;
const emit = (value: Record<string, unknown>) =>
  process.stdout.write(JSON.stringify(value) + "\n");
const host = (
  method: string,
  params: JSONValue,
  sessionID: string,
  signal?: AbortSignal,
): Promise<JSONValue> =>
  new Promise((resolve, reject) => {
    const requestID = randomUUID();
    const abort = () => {
      pending.delete(requestID);
      reject(Error("Cancelled"));
    };
    if (signal?.aborted) {
      reject(Error("Cancelled"));
      return;
    }
    signal?.addEventListener("abort", abort, { once: true });
    pending.set(requestID, {
      resolve,
      reject,
      cleanup: () => signal?.removeEventListener("abort", abort),
    });
    emit({ type: "host_request", requestID, method, params, sessionID });
  });
async function command(frame: Record<string, unknown>) {
  const requestID = frame["requestID"];
  try {
    let result: unknown = {
      outputs: agent?.outputs ?? null,
    };
    switch (frame["type"]) {
      case "host_response": {
        const p = pending.get(String(requestID));
        if (p) {
          pending.delete(String(requestID));
          p.cleanup();
          if (typeof frame["error"] === "string")
            p.reject(Error(frame["error"]));
          else p.resolve(frame["result"] as JSONValue);
        }
        return;
      }
      case "open": {
        if (agent) await agent.dispose();
        agent = await CoreAgent.create({
          dataRoot: String(frame["dataRoot"]),
          sessionID: String(frame["sessionID"]),
          model: frame["model"] as CoreModel,
          host,
          emit,
          ...(typeof frame["instruction"] === "string"
            ? { instruction: frame["instruction"] }
            : {}),
        });
        emit({ type: "transcript", messages: agent.transcript() });
        result = { capabilities: agent.capabilities() };
        break;
      }
      case "prompt": {
        if (!agent) throw Error("Open session first");
        await agent.prompt(
          String(frame["text"]),
          (frame["images"] as {
            type: "image";
            data: string;
            mimeType: string;
          }[]) ?? [],
          frame["maxSteps"] as number | undefined,
          frame["reasoning"] as string | undefined,
        );
        result = { outputs: agent.outputs ?? null };
        break;
      }
      case "tune": {
        if (!agent) throw Error("Open session first");
        const capabilities = await agent.tune({
          ...(frame["model"]
            ? { model: frame["model"] as CoreModel }
            : {}),
          ...(typeof frame["reasoning"] === "string"
            ? { reasoning: frame["reasoning"] }
            : {}),
        });
        result = { capabilities };
        break;
      }
      case "usage": {
        if (!agent) throw Error("Open session first");
        const usage = agent.usage();
        emit({ type: "usage", value: usage });
        result = usage;
        break;
      }
      case "compact": {
        if (!agent) throw Error("Open session first");
        result = await agent.compact();
        break;
      }
      case "steer":
        await agent?.steer(String(frame["text"]));
        break;
      case "cancel":
        await agent?.cancel();
        for (const p of pending.values()) {
          p.cleanup();
          p.reject(Error("Cancelled"));
        }
        pending.clear();
        break;
      default:
        throw Error("Unknown command");
    }
    emit({
      type: "response",
      requestID,
      result,
    });
  } catch (error) {
    emit({
      type: "response",
      requestID,
      error: error instanceof Error ? error.message : "Agent request failed",
    });
  }
}
const input = createInterface({ input: process.stdin, crlfDelay: Infinity });
// Deliberately do not await: prompt waits for host/auth replies on the same reader.
input.on("line", (line) => {
  try {
    void command(JSON.parse(line) as Record<string, unknown>);
  } catch {
    emit({ type: "protocol_error", error: "Invalid JSON frame" });
  }
});
input.on("close", () => {
  for (const p of pending.values()) {
    p.cleanup();
    p.reject(Error("Host disconnected"));
  }
  pending.clear();
  void agent?.dispose().finally(() => process.exit(0));
});
