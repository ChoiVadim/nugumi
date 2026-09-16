import test from "node:test";
import assert from "node:assert/strict";
import {
  mkdtemp,
  readFile,
  writeFile,
  readdir,
  rm,
  mkdir,
  symlink,
} from "node:fs/promises";
import { tmpdir } from "node:os";
import { transformMessages } from "@earendil-works/pi-ai/api/transform-messages";
import { join } from "node:path";
import {
  createProvider,
  createAssistantMessageEventStream,
  type AssistantMessage,
  type Context,
  type Model,
  type SimpleStreamOptions,
} from "@earendil-works/pi-ai";
import {
  CoreAgent,
  nativeRuntime,
  workspaceOperation,
  type JSONValue,
  type Host,
} from "../dist/core-agent.js";

type ToolAction = { name: string; arguments: Record<string, unknown> };
type Action = ToolAction | { text: string; tool: ToolAction } | string;
function controlled(
  next: (context: Context, signal?: AbortSignal) => Promise<Action>,
  configuration: {
    supportsReasoning?: boolean;
    observeOptions?: (options: SimpleStreamOptions | undefined) => void;
    textStopReason?: "stop" | "length";
  } = {},
) {
  const model: Model<string> = {
    id: "controlled",
    name: "Controlled",
    provider: "controlled",
    api: "controlled",
    baseUrl: "memory://controlled",
    reasoning: configuration.supportsReasoning ?? false,
    input: ["text", "image"],
    contextWindow: 100000,
    maxTokens: 4096,
    cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
  };
  const stream = (
    m: Model<string>,
    context: Context,
    options?: SimpleStreamOptions,
  ) => {
    configuration.observeOptions?.(options);
    const events = createAssistantMessageEventStream();
    const base: AssistantMessage = {
      role: "assistant",
      content: [],
      api: m.api,
      provider: m.provider,
      model: m.id,
      usage: {
        input: 0,
        output: 0,
        cacheRead: 0,
        cacheWrite: 0,
        totalTokens: 0,
        cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
      },
      stopReason: "stop",
      timestamp: Date.now(),
    };
    events.push({ type: "start", partial: base });
    void Promise.resolve()
      .then(() => {
        if (options?.signal?.aborted) throw Error("Cancelled");
        return next(context, options?.signal);
      })
      .then((action) => {
        const message: AssistantMessage = {
          ...base,
          content:
            typeof action === "string"
              ? [{ type: "text", text: action }]
              : "tool" in action
                ? [
                    { type: "text", text: action.text },
                    {
                      type: "toolCall",
                      id: crypto.randomUUID(),
                      name: action.tool.name,
                      arguments: action.tool.arguments,
                    },
                  ]
                : [
                  {
                    type: "toolCall",
                    id: crypto.randomUUID(),
                    name: action.name,
                    arguments: action.arguments,
                  },
                ],
          stopReason: typeof action === "string" ? (configuration.textStopReason ?? "stop") : "toolUse",
        };
        if (typeof action === "string" || "tool" in action)
          events.push({
            type: "text_delta",
            contentIndex: 0,
            delta: typeof action === "string" ? action : action.text,
            partial: message,
          });
        events.push({
          type: "done",
          reason: message.stopReason as "stop" | "toolUse" | "length",
          message,
        });
        events.end();
      })
      .catch(() => {
        events.push({
          type: "error",
          reason: "aborted",
          error: { ...base, stopReason: "aborted", errorMessage: "Cancelled" },
        });
        events.end();
      });
    return events;
  };
  return createProvider({
    id: "controlled",
    name: "Controlled",
    models: [model],
    auth: {
      apiKey: {
        name: "Test",
        resolve: async () => ({ auth: {}, source: "Test" }),
      },
    },
    api: { stream, streamSimple: stream },
  });
}
async function temporary(run: (root: string) => Promise<void>) {
  const root = await mkdtemp(join(tmpdir(), "gizmate-core-"));
  try {
    await run(root);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
}
const noop: Host = async () => ({});

test("native Pi persists and resumes structured tools, late clarification and multiple outputs", async () =>
  temporary(async (root) => {
    const seen: string[] = [];
    const events: Record<string, unknown>[] = [];
    let turn = 0;
    const actions: Action[] = [
      { name: "gizmos_list", arguments: {} },
      {
        name: "ask_user",
        arguments: {
          questions: [
            {
              question: "Which source?",
              options: ["Current selection", "Local notes"],
            },
          ],
        },
      },
      {
        name: "agent_finish",
        arguments: {
          outputs: {
            report: "Done",
            sources: [{ title: "Source", count: 2 }],
            complete: true,
          },
        },
      },
      "Finished",
    ];
    const provider = controlled(async (context) => {
      if (turn === 1) {
        const result = context.messages.at(-1);
        assert.equal(result?.role, "toolResult");
        assert.match(JSON.stringify(result), /catalog/);
      }
      if (turn === 2)
        assert.match(JSON.stringify(context.messages), /Local notes/);
      return actions[turn++]!;
    });
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "home",
      model: { provider: "controlled", id: "controlled" },
      provider,
      emit: (event) => events.push(event),
      host: async (method) => {
        seen.push(method);
        return method === "ask_user"
          ? { answers: ["Local notes"] }
          : { catalog: [{ id: "explain" }] };
      },
    });
    await agent.prompt("Research this");
    assert.deepEqual(seen, ["gizmos.list", "ask_user"]);
    assert.deepEqual(agent.outputs, {
      report: "Done",
      sources: [{ title: "Source", count: 2 }],
      complete: true,
    });
    assert.ok(events.some((e) => e["type"] === "tool"));
    assert.ok(events.some((e) => e["type"] === "text"));
    const file = agent.session.sessionFile!;
    await agent.dispose();
    assert.match(await readFile(file, "utf8"), /Research this/);
    const reopened = await CoreAgent.create({
      dataRoot: root,
      sessionID: "home",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async (context) => {
        assert.match(JSON.stringify(context.messages), /Research this/);
        assert.match(JSON.stringify(context.messages), /Local notes/);
        return "Resumed";
      }),
      host: noop,
      emit: () => {},
    });
    assert.ok(reopened.transcript().some((m) => m.text === "Research this"));
    await reopened.prompt("Continue");
    await reopened.dispose();
  }));

test("ask_user forwards each question with two to four nonempty choices", async () =>
  temporary(async (root) => {
    const requests: JSONValue[] = [];
    let turn = 0;
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "structured-question",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async () =>
        turn++ === 0
          ? {
              name: "ask_user",
              arguments: {
                questions: [
                  {
                    question: "Where should the result go?",
                    options: ["Panel", "Clipboard"],
                  },
                  {
                    question: "How much detail should it include?",
                    options: ["Brief", "Normal", "Detailed", "Complete"],
                  },
                ],
              },
            }
          : "Done",
      ),
      host: async (method, params) => {
        assert.equal(method, "ask_user");
        requests.push(params);
        return { answers: ["Clipboard", "Detailed"] };
      },
      emit: () => {},
    });
    await agent.prompt("Choose a result destination");
    assert.deepEqual(requests, [
      {
        questions: [
          {
            question: "Where should the result go?",
            options: ["Panel", "Clipboard"],
          },
          {
            question: "How much detail should it include?",
            options: ["Brief", "Normal", "Detailed", "Complete"],
          },
        ],
      },
    ]);
    await agent.dispose();
  }));

test("visible transcript suppresses assistant text that accompanied tool use", async () =>
  temporary(async (root) => {
    const events: Record<string, unknown>[] = [];
    let turn = 0;
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "quiet-tools",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async () =>
        turn++ === 0
          ? {
              text: "I will inspect the available gizmos.",
              tool: { name: "gizmos_list", arguments: {} },
            }
          : "Here are the available gizmos.",
      ),
      host: noop,
      emit: (event) => events.push(event),
    });
    await agent.prompt("List my gizmos");
    assert.deepEqual(
      events
        .filter((event) => event["type"] === "text")
        .map((event) => event["delta"]),
      ["Here are the available gizmos."],
    );
    assert.deepEqual(agent.transcript(), [
      { role: "user", text: "List my gizmos" },
      { role: "assistant", text: "Here are the available gizmos." },
    ]);
    await agent.dispose();
  }));

test("output limit preserves partial text in events and resumed transcript and rejects with recovery guidance", async () =>
  temporary(async (root) => {
    const events: Record<string, unknown>[] = [];
    const options = {
      dataRoot: root,
      sessionID: "output-limit",
      model: { provider: "controlled", id: "controlled" },
      host: noop,
      emit: (event: Record<string, unknown>) => events.push(event),
    };
    const agent = await CoreAgent.create({
      ...options,
      provider: controlled(async () => "Useful partial answer", { textStopReason: "length" }),
    });
    try {
      await assert.rejects(agent.prompt("Explain this"), /output limit.*(?:continue|shorter)/i);
      assert.deepEqual(events.filter((event) => event["type"] === "text").map((event) => event["delta"]), ["Useful partial answer"]);
      assert.deepEqual(agent.transcript(), [
        { role: "user", text: "Explain this" },
        { role: "assistant", text: "Useful partial answer" },
      ]);
    } finally {
      await agent.dispose();
    }
    const reopened = await CoreAgent.create({ ...options, provider: controlled(async () => "Continued answer") });
    try {
      assert.equal(reopened.transcript().at(-1)?.text, "Useful partial answer");
      await reopened.prompt("Continue");
      assert.equal(reopened.transcript().at(-1)?.text, "Continued answer");
    } finally {
      await reopened.dispose();
    }
  }));

test("sessions are independent and preserve native image blocks", async () =>
  temporary(async (root) => {
    for (const id of ["first", "second"]) {
      const agent = await CoreAgent.create({
        dataRoot: root,
        sessionID: id,
        model: { provider: "controlled", id: "controlled" },
        provider: controlled(async (context) => {
          assert.doesNotMatch(
            JSON.stringify(context),
            id === "first" ? /secret-second/ : /secret-first/,
          );
          if (id === "first")
            assert.match(JSON.stringify(context), /image\/png/);
          return id;
        }),
        host: noop,
        emit: () => {},
      });
      await agent.prompt(
        "secret-" + id,
        id === "first"
          ? [{ type: "image", data: "aGVsbG8=", mimeType: "image/png" }]
          : [],
      );
      await agent.dispose();
    }
    assert.equal((await readdir(join(root, "sessions"))).length, 2);
  }));

test("cancellation rejects a pending question after an earlier tool and session remains resumable", async () =>
  temporary(async (root) => {
    let turn = 0;
    let questionReady: () => void = () => {};
    const ready = new Promise<void>((resolve) => {
      questionReady = resolve;
    });
    const provider = controlled(async () =>
      turn++ === 0
        ? { name: "gizmos_list", arguments: {} }
        : {
            name: "ask_user",
            arguments: {
              questions: [
                {
                  question: "Continue?",
                  options: ["Continue", "Stop"],
                },
              ],
            },
          },
    );
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "cancel",
      model: { provider: "controlled", id: "controlled" },
      provider,
      emit: () => {},
      host: async (method, _params, _id, signal) => {
        if (method !== "ask_user") return [];
        questionReady();
        return new Promise<JSONValue>((_resolve, reject) => {
          signal?.addEventListener("abort", () => reject(Error("Cancelled")), {
            once: true,
          });
        });
      },
    });
    const running = agent.prompt("Start");
    await ready;
    await agent.cancel();
    await assert.rejects(running, { message: "Cancelled" });
    await agent.dispose();
    const resumed = await CoreAgent.create({
      dataRoot: root,
      sessionID: "cancel",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async () => "Recovered"),
      host: noop,
      emit: () => {},
    });
    await resumed.prompt("Continue");
    await resumed.dispose();
  }));

test("workspace traversal and symlink escapes are rejected; exact edits preserve content", async () =>
  temporary(async (root) => {
    const workspace = join(root, "workspace");
    await mkdir(workspace);
    await workspaceOperation(workspace, "write", {
      path: "nested/file.txt",
      text: "Hello World",
    });
    await workspaceOperation(workspace, "edit", {
      path: "nested/file.txt",
      oldText: "World",
      text: "Gizmate",
    });
    assert.equal(
      await workspaceOperation(workspace, "read", { path: "nested/file.txt" }),
      "Hello Gizmate",
    );
    await assert.rejects(
      workspaceOperation(workspace, "read", { path: "../outside" }),
      /relative/,
    );
    await symlink(root, join(workspace, "escape"));
    await assert.rejects(
      workspaceOperation(workspace, "write", {
        path: "escape/outside",
        text: "bad",
      }),
      /symlink/,
    );
  }));

test("native provider preserves selected model and privately resolves fresh host auth", async () => {
  for (const provider of [
    "openAICodex",
    "anthropicClaudeCode",
    "openAI",
    "gemini",
    "openRouter",
  ]) {
    let calls = 0;
    const { runtime, model } = await nativeRuntime(
      { provider, id: "exact-selected-model" },
      async (method, params) => {
        assert.equal(method, "model_auth");
        assert.deepEqual(params, { provider });
        calls++;
        return { accessTokenOrKey: "test-key-" + calls };
      },
      "auth",
    );
    assert.equal(model.id, "exact-selected-model");
    assert.ok(runtime.getModel(model.provider, model.id));
    const first = await runtime.getAuth(model);
    const second = await runtime.getAuth(model);
    assert.notDeepEqual(first, second);
    assert.ok(calls >= 2);
  }
});

test("local Ollama uses a non-secret compatibility token without requesting host auth", async () => {
  let hostCalls = 0;
  const { runtime, model } = await nativeRuntime(
    { provider: "ollama", id: "gpt-oss:20b" },
    async () => {
      hostCalls++;
      throw Error("local Ollama must not request credentials");
    },
    "ollama-auth",
  );

  assert.equal(model.provider, "ollama");
  const resolved = await runtime.getAuth(model);
  assert.ok(resolved);
  assert.equal(resolved.auth.apiKey, "ollama");
  assert.equal(resolved.source, "Gizmate");
  assert.equal(hostCalls, 0);
});

test("catalog exposes authoritative manifest schema and staging errors are repairable without install", async () =>
  temporary(async (root) => {
    let turn = 0,
      stages = 0;
    const emitted: Record<string, unknown>[] = [];
    const draft = {
      draftID: "exact-revision",
      manifest: { id: "created" },
      fingerprint: "unchanged",
    };
    const provider = controlled(async (context) => {
      assert.ok(context.tools?.every((tool) => tool.name !== "model_auth"));
      if (turn++ === 0) return { name: "capabilities_list", arguments: {} };
      if (turn === 2) {
        assert.match(
          JSON.stringify(context.messages.at(-1)),
          /GizmoManifestV2/,
        );
        return {
          name: "gizmos_stage",
          arguments: { manifest: { id: "invalid" }, files: {} },
        };
      }
      if (turn === 3) {
        assert.match(
          JSON.stringify(context.messages.at(-1)),
          /Missing operations/,
        );
        return {
          name: "gizmos_stage",
          arguments: { manifest: { id: "created" }, files: {} },
        };
      }
      return "The draft is ready to save";
    });
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "draft",
      model: { provider: "controlled", id: "controlled" },
      provider,
      emit: (event) => emitted.push(event),
      host: async (method) => {
        if (method === "capabilities.list")
          return { runtimes: ["prompt", "python", "agent"] };
        assert.equal(method, "gizmos.stage");
        if (++stages === 1) throw Error("Missing operations");
        return draft;
      },
    });
    await agent.prompt("Create a gizmo");
    assert.equal(stages, 2);
    assert.deepEqual(
      emitted.find((event) => event["type"] === "draft")?.["value"],
      draft,
    );
    await agent.dispose();
  }));

test("library management tools expose typed schemas and route exact host requests", async () =>
  temporary(async (root) => {
    const actions: Action[] = [
      {
        name: "gizmos_activate",
        arguments: {
          draftID: "draft-1",
          fingerprint: "sha256:exact",
          expectedActiveRevision: "r1",
        },
      },
      {
        name: "gizmos_delete",
        arguments: {
          gizmoID: "weather",
          expectedActiveRevision: "r2",
          expectedWorkspaceRevision: 4,
        },
      },
      {
        name: "gizmos_restore",
        arguments: {
          gizmoID: "weather",
          revision: "r1",
          expectedWorkspaceRevision: 5,
        },
      },
      { name: "gizmos_open", arguments: { gizmoID: "weather" } },
      { name: "workspace_inspect", arguments: {} },
      {
        name: "workspace_apply",
        arguments: {
          expectedRevision: 6,
          operations: [
            {
              op: "setEdge",
              edge: "left",
              gizmoIDs: ["weather", "explain"],
            },
          ],
        },
      },
      "Managed the library",
    ];
    const expectedTools: Record<string, string[]> = {
      gizmos_activate: ["draftID", "fingerprint", "expectedActiveRevision"],
      gizmos_delete: [
        "gizmoID",
        "expectedActiveRevision",
        "expectedWorkspaceRevision",
      ],
      gizmos_restore: ["gizmoID", "revision", "expectedWorkspaceRevision"],
      gizmos_open: ["gizmoID"],
      workspace_inspect: [],
      workspace_apply: ["expectedRevision", "operations"],
    };
    const operationNames = [
      "setRingSlot",
      "upsertFolder",
      "removeFolder",
      "setEdge",
      "setDismissal",
      "setShortcut",
      "setOverride",
      "setBundledEnabled",
    ];
    let turn = 0;
    const calls: { method: string; params: JSONValue }[] = [];
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "library-management",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async (context) => {
        if (turn === 0) {
          const tools = new Map(
            context.tools?.map((tool) => [tool.name, JSON.stringify(tool)]),
          );
          for (const [name, fields] of Object.entries(expectedTools)) {
            assert.ok(tools.has(name), `${name} must be model-visible`);
            for (const field of fields)
              assert.match(tools.get(name)!, new RegExp(`\\b${field}\\b`));
          }
          for (const operation of operationNames)
            assert.match(tools.get("workspace_apply")!, new RegExp(operation));
        }
        return actions[turn++]!;
      }),
      host: async (method, params) => {
        calls.push({ method, params });
        return { revision: calls.length };
      },
      emit: () => {},
    });
    await agent.prompt("Manage my active gizmos and placement");
    assert.deepEqual(
      calls.map((call) => call.method),
      [
        "gizmos.activate",
        "gizmos.delete",
        "gizmos.restore",
        "gizmos.open",
        "workspace.inspect",
        "workspace.apply",
      ],
    );
    assert.deepEqual(calls.at(-1)?.params, {
      expectedRevision: 6,
      operations: [
        {
          op: "setEdge",
          edge: "left",
          gizmoIDs: ["weather", "explain"],
        },
      ],
    });
    await agent.dispose();
  }));

test("first user message is durable before any model response arrives", async () =>
  temporary(async (root) => {
    let started: () => void = () => {};
    const ready = new Promise<void>((resolve) => {
      started = resolve;
    });
    const provider = controlled(async (_context, signal) => {
      started();
      return new Promise<Action>((_resolve, reject) =>
        signal?.addEventListener("abort", () => reject(Error("Cancelled")), {
          once: true,
        }),
      );
    });
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "first-message",
      model: { provider: "controlled", id: "controlled" },
      provider,
      host: noop,
      emit: () => {},
    });
    const running = agent.prompt("Persist this before inference completes");
    await ready;
    assert.match(
      await readFile(agent.session.sessionFile!, "utf8"),
      /Persist this before inference completes/,
    );
    await agent.cancel();
    await assert.rejects(running, /Cancelled/);
    await agent.dispose();
  }));

test("steering joins native session context while a tool is running", async () =>
  temporary(async (root) => {
    let release: (value: JSONValue) => void = () => {};
    let ready: () => void = () => {};
    const started = new Promise<void>((resolve) => {
      ready = resolve;
    });
    let turn = 0;
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "steering",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async (context) => {
        if (turn++ === 0) return { name: "gizmos_list", arguments: {} };
        assert.match(
          JSON.stringify(context.messages),
          /Use the newer instruction/,
        );
        return "Updated";
      }),
      host: async () => {
        ready();
        return new Promise<JSONValue>((resolve) => {
          release = resolve;
        });
      },
      emit: () => {},
    });
    const running = agent.prompt("Original instruction");
    await started;
    await agent.steer("Use the newer instruction");
    release([]);
    await running;
    assert.ok(
      agent
        .transcript()
        .some((message) => message.text === "Use the newer instruction"),
    );
    await agent.dispose();
  }));

test("workspace rejects dangling symlink leaves and ancestors without creating external targets", async () =>
  temporary(async (root) => {
    const workspace = join(root, "workspace");
    await mkdir(workspace);
    const outsideFile = join(root, "outside-missing.txt");
    await symlink(outsideFile, join(workspace, "dangling-leaf"));
    await assert.rejects(
      workspaceOperation(workspace, "write", {
        path: "dangling-leaf",
        text: "escaped",
      }),
      /symlink/,
    );
    await assert.rejects(readFile(outsideFile), { code: "ENOENT" });
    const outsideDirectory = join(root, "outside-missing-directory");
    await symlink(outsideDirectory, join(workspace, "dangling-parent"));
    await assert.rejects(
      workspaceOperation(workspace, "write", {
        path: "dangling-parent/file.txt",
        text: "escaped",
      }),
      /symlink/,
    );
    await assert.rejects(readdir(outsideDirectory), { code: "ENOENT" });
    await workspaceOperation(workspace, "write", {
      path: "normal/new/file.txt",
      text: "within workspace",
    });
    assert.equal(
      await readFile(join(workspace, "normal/new/file.txt"), "utf8"),
      "within workspace",
    );
  }));

test("workspace edits insert replacement metacharacters literally and enforce the final size bound", async () =>
  temporary(async (root) => {
    const workspace = join(root, "workspace");
    await mkdir(workspace);
    for (const text of ["$&", "$$", "$`", "$'"]) {
      await workspaceOperation(workspace, "write", {
        path: "literal.txt",
        text: "left OLD right",
      });
      await workspaceOperation(workspace, "edit", {
        path: "literal.txt",
        oldText: "OLD",
        text,
      });
      assert.equal(
        await workspaceOperation(workspace, "read", { path: "literal.txt" }),
        "left " + text + " right",
      );
    }
    await workspaceOperation(workspace, "write", {
      path: "limit.txt",
      text: "a".repeat(1999999) + "X",
    });
    await assert.rejects(
      workspaceOperation(workspace, "edit", {
        path: "limit.txt",
        oldText: "X",
        text: "YZ",
      }),
      /2 MB/,
    );
    assert.equal(
      (await readFile(join(workspace, "limit.txt"), "utf8")).length,
      2000000,
    );
    await writeFile(
      join(workspace, "oversized.txt"),
      "a".repeat(2000000) + "X",
    );
    await assert.rejects(
      workspaceOperation(workspace, "edit", {
        path: "oversized.txt",
        oldText: "X",
        text: "",
      }),
      /2 MB/,
    );
  }));

test("artifact reads preserve full selected references and reject missing identity", async () =>
  temporary(async (root) => {
    const reference = {
      id: "table",
      revision: "revision-3",
      path: ["rows", "2"],
    };
    let turn = 0;
    let calls = 0;
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "reference",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async (context) => {
        if (turn++ === 0) return { name: "artifacts_read", arguments: {} };
        if (turn === 2) {
          assert.match(
            JSON.stringify(context.messages.at(-1)),
            /Supply an artifact/,
          );
          return { name: "artifacts_read", arguments: { reference } };
        }
        return "Read selected row";
      }),
      host: async (method, params) => {
        assert.equal(method, "artifacts.read");
        assert.deepEqual(params, { reference });
        calls++;
        return { value: { selected: true } };
      },
      emit: () => {},
    });
    await agent.prompt("Read this row");
    assert.equal(calls, 1);
    await agent.dispose();
  }));

test("tool budget blocks side effects at N+1 while allowing typed finish and resets per run", async () =>
  temporary(async (root) => {
    let turn = 0,
      calls = 0;
    const actions: Action[] = [
      { name: "gizmos_list", arguments: {} },
      {
        name: "workspace_write",
        arguments: { path: "blocked.txt", text: "must not exist" },
      },
      { name: "gizmos_run", arguments: { gizmoID: "side-effect" } },
      {
        name: "agent_finish",
        arguments: { outputs: { report: "Collected results", partial: true } },
      },
      "Finished",
      {
        name: "workspace_write",
        arguments: { path: "next-run.txt", text: "allowed" },
      },
      { name: "agent_finish", arguments: { outputs: { report: "Next run" } } },
      "Finished",
    ];
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "limited",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async (context) => {
        if (turn === 2 || turn === 3)
          assert.match(
            JSON.stringify(context.messages.at(-1)),
            /Tool execution limit reached/,
          );
        return actions[turn++]!;
      }),
      host: async () => {
        calls++;
        return [];
      },
      emit: () => {},
    });
    await agent.prompt("Bounded run", [], 1);
    assert.equal(calls, 1);
    await assert.rejects(readFile(join(agent.workspace, "blocked.txt")), {
      code: "ENOENT",
    });
    assert.deepEqual(agent.outputs, {
      report: "Collected results",
      partial: true,
    });
    await agent.prompt("New run", [], 1);
    assert.equal(
      await readFile(join(agent.workspace, "next-run.txt"), "utf8"),
      "allowed",
    );
    assert.deepEqual(agent.outputs, { report: "Next run" });
    await agent.dispose();
  }));

test("tool budgets are session-local; failed attempts count and invalid budgets fail before inference", async () =>
  temporary(async (root) => {
    const make = async (sessionID: string) => {
      let turn = 0;
      return CoreAgent.create({
        dataRoot: root,
        sessionID,
        model: { provider: "controlled", id: "controlled" },
        provider: controlled(
          async () =>
            [
              { name: "workspace_read", arguments: { path: "missing.txt" } },
              {
                name: "workspace_write",
                arguments: { path: "result.txt", text: "created" },
              },
              { name: "agent_finish", arguments: { outputs: { done: true } } },
              "Finished",
            ][turn++] as Action,
        ),
        host: noop,
        emit: () => {},
      });
    };
    const limited = await make("limited"),
      unlimited = await make("unlimited");
    for (const value of [0, 101, 1.5, Number.NaN])
      await assert.rejects(limited.prompt("Invalid", [], value), /maxSteps/);
    await Promise.all([
      limited.prompt("Limited", [], 1),
      unlimited.prompt("Unlimited"),
    ]);
    await assert.rejects(readFile(join(limited.workspace, "result.txt")), {
      code: "ENOENT",
    });
    assert.equal(
      await readFile(join(unlimited.workspace, "result.txt"), "utf8"),
      "created",
    );
    await limited.dispose();
    await unlimited.dispose();
  }));

test("selected reasoning reaches native provider options and changes without resetting history", async () =>
  temporary(async (root) => {
    const levels: (string | undefined)[] = [];
    let turn = 0;
    const options = {
      dataRoot: root,
      sessionID: "reasoning",
      model: { provider: "controlled", id: "controlled" },
      host: noop,
      emit: () => {},
    };
    const agent = await CoreAgent.create({
      ...options,
      provider: controlled(
        async (context) => {
          if (turn++ > 0)
            assert.match(
              JSON.stringify(context.messages),
              /First reasoning request/,
            );
          return "Done";
        },
        {
          supportsReasoning: true,
          observeOptions: (options) => levels.push(options?.reasoning),
        },
      ),
    });
    const sessionFile = agent.session.sessionFile,
      sessionID = agent.session.sessionId;
    await assert.rejects(
      agent.prompt("Invalid", [], undefined, "unsupported"),
      /reasoning/,
    );
    await agent.prompt("First reasoning request", [], undefined, "low");
    await agent.prompt("Second reasoning request", [], undefined, "high");
    await agent.prompt("Disabled reasoning request", [], undefined, "off");
    await agent.prompt("Default reasoning request");
    assert.deepEqual(levels, ["low", "high", undefined, undefined]);
    assert.equal(agent.session.sessionFile, sessionFile);
    assert.equal(agent.session.sessionId, sessionID);
    await agent.dispose();
    const reopened = await CoreAgent.create({
      ...options,
      provider: controlled(
        async (context) => {
          assert.match(
            JSON.stringify(context.messages),
            /First reasoning request/,
          );
          return "Resumed";
        },
        {
          supportsReasoning: true,
          observeOptions: (options) => assert.equal(options?.reasoning, "low"),
        },
      ),
    });
    await reopened.prompt("Resume with lower reasoning", [], undefined, "low");
    assert.equal(reopened.session.sessionFile, sessionFile);
    await reopened.dispose();
  }));

test("tune changes supported reasoning without clearing messages and reports model capabilities", async () =>
  temporary(async (root) => {
    const levels: (string | undefined)[] = [];
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "tune",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async () => "Done", {
        supportsReasoning: true,
        observeOptions: (options) => levels.push(options?.reasoning),
      }),
      host: noop,
      emit: () => {},
    });
    await agent.prompt("Keep this message", [], undefined, "low");
    const before = agent.transcript();
    const capabilities = await agent.tune({ reasoning: "high" });
    assert.deepEqual(agent.transcript(), before);
    assert.equal(capabilities.model.id, "controlled");
    assert.equal(capabilities.model.provider, "controlled");
    assert.equal(capabilities.model.supportsImages, true);
    assert.equal(capabilities.reasoning.selected, "high");
    assert.ok(capabilities.reasoning.available.includes("high"));
    await assert.rejects(
      agent.tune({ reasoning: "not-a-level" }),
      /unsupported.*reasoning/i,
    );
    assert.deepEqual(agent.transcript(), before);
    await agent.prompt("Use the tuned level");
    assert.deepEqual(levels, ["low", "high"]);
    await agent.dispose();
  }));

test("usage reports context and session fields without inventing provider limits", async () =>
  temporary(async (root) => {
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "usage",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async () => "Done"),
      host: noop,
      emit: () => {},
    });
    const initial = agent.usage();
    assert.deepEqual(initial.providerLimits, { state: "unavailable" });
    assert.equal(initial.context?.contextWindow, 100000);
    assert.equal(initial.session, null);
    await agent.prompt("Measure this turn");
    assert.deepEqual(agent.usage().session, {
      inputTokens: 0,
      outputTokens: 0,
      cacheReadTokens: 0,
      cacheWriteTokens: 0,
      cost: 0,
    });
    assert.deepEqual(agent.usage().providerLimits, { state: "unavailable" });
    await agent.dispose();
  }));

test("successful turns and compaction emit current usage without changing the visible transcript", async () =>
  temporary(async (root) => {
    const events: Record<string, unknown>[] = [];
    const agent = await CoreAgent.create({
      dataRoot: root,
      sessionID: "compact",
      model: { provider: "controlled", id: "controlled" },
      provider: controlled(async () => "Done"),
      host: noop,
      emit: (event) => events.push(event),
    });
    await agent.prompt("Keep this visible");
    assert.equal(events.filter((event) => event["type"] === "usage").length, 1);
    const before = agent.transcript();
    let compacted = false;
    agent.session.compact = async () => {
      compacted = true;
      return {} as Awaited<ReturnType<typeof agent.session.compact>>;
    };
    const usage = await agent.compact();
    assert.equal(compacted, true);
    assert.deepEqual(agent.transcript(), before);
    assert.deepEqual(events.at(-1), { type: "usage", value: usage });
    await agent.dispose();
  }));

test("reopening an interrupted native tool call does not replay its side effect", async () =>
  temporary(async (root) => {
    let hostCalls = 0;
    const options = {
      dataRoot: root,
      sessionID: "interrupted-tool",
      model: { provider: "controlled", id: "controlled" },
      host: async () => {
        hostCalls++;
        return {};
      },
      emit: () => {},
    };
    const original = await CoreAgent.create({
      ...options,
      provider: controlled(async () => "Ready"),
    });
    await original.prompt("Before interruption");
    const previous = original.session.messages.find(
      (message) => message.role === "assistant",
    ) as AssistantMessage;
    original.session.sessionManager.appendMessage({
      ...previous,
      content: [
        {
          type: "toolCall",
          id: "unfinished-call",
          name: "gizmos_run",
          arguments: { gizmoID: "side-effect" },
        },
      ],
      stopReason: "toolUse",
      timestamp: Date.now(),
    });
    await original.dispose();
    const provider = controlled(async (context) => {
      const normalized = transformMessages(
        context.messages,
        provider.getModels()[0]!,
      );
      const result = normalized.find(
        (message) =>
          message.role === "toolResult" &&
          message.toolCallId === "unfinished-call",
      );
      assert.equal(result?.role, "toolResult");
      assert.equal(result?.role === "toolResult" && result.isError, true);
      assert.match(JSON.stringify(result), /No result provided/);
      return "The previous call was interrupted";
    });
    const reopened = await CoreAgent.create({ ...options, provider });
    assert.equal(hostCalls, 0);
    await reopened.prompt("Inspect what happened");
    assert.equal(hostCalls, 0);
    await reopened.dispose();
  }));
