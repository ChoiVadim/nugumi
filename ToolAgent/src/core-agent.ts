import {
  createProvider,
  InMemoryCredentialStore,
  type Model,
  type Provider,
} from "@earendil-works/pi-ai";
import { openAICompletionsApi } from "@earendil-works/pi-ai/api/openai-completions.lazy";
import {
  createAgentSession,
  DefaultResourceLoader,
  ModelRuntime,
  SessionManager,
  SettingsManager,
  defineTool,
  type AgentSession,
} from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { gizmoWireSchemaV2 } from "./gizmo-protocol.js";
import {
  mkdir,
  readFile,
  writeFile,
  readdir,
  realpath,
  stat,
  lstat,
  rename,
} from "node:fs/promises";
import { resolve, dirname, relative, isAbsolute, join } from "node:path";
import { createHash, randomUUID } from "node:crypto";

export type JSONValue =
  | null
  | boolean
  | number
  | string
  | JSONValue[]
  | { [key: string]: JSONValue };
export type Host = (
  method: string,
  params: JSONValue,
  sessionID: string,
  signal?: AbortSignal,
) => Promise<JSONValue>;
export interface CoreModel {
  provider: string;
  id: string;
  supportsImages?: boolean;
}
export interface CoreAgentCapabilities {
  model: CoreModel & { supportsImages: boolean };
  reasoning: { selected: string; available: string[] };
}
export interface CoreAgentUsage {
  context: {
    tokens: number | null;
    contextWindow: number;
    percent: number | null;
  } | null;
  session: {
    inputTokens: number;
    outputTokens: number;
    cacheReadTokens: number;
    cacheWriteTokens: number;
    cost: number;
  } | null;
  providerLimits: { state: "unavailable" };
}
export interface CoreAgentTune {
  model?: CoreModel;
  reasoning?: string;
}
export interface CoreOptions {
  dataRoot: string;
  sessionID: string;
  model: CoreModel;
  instruction?: string;
  host: Host;
  emit: (event: Record<string, unknown>) => void;
  provider?: Provider;
}
const systemPrompt = `You are Gizmate. Act directly to create, inspect, repair, and run gizmos. Discover exact schemas and capabilities with catalog tools; never invent either. The active gizmo library and its Ring, Edges, pins, shortcuts, and overrides are manageable through gizmos and workspace tools; inspect current revisions before mutations. File workspace tools stay in the private session workspace. gizmos_stage validates and stages an exact package, never installs it; preview drafts with gizmos_run and their draftID. Keep assistant text quiet while tools work: do not expose reasoning or routine tool progress. Use ask_user only for a missing decision, with two to four short choices per question. Keep artifacts and custom-agent outputs typed; a custom agent ends with named outputs through agent_finish. Ordinary conversation ends with a natural-language final answer. Never expose credentials.`;
const providers: Record<string, { id: string; api: string; baseUrl: string }> =
  {
    openAICodex: {
      id: "openai-codex",
      api: "openai-codex-responses",
      baseUrl: "https://chatgpt.com/backend-api",
    },
    anthropic: {
      id: "anthropic",
      api: "anthropic-messages",
      baseUrl: "https://api.anthropic.com",
    },
    anthropicClaudeCode: {
      id: "anthropic",
      api: "anthropic-messages",
      baseUrl: "https://api.anthropic.com",
    },
    openAI: {
      id: "openai",
      api: "openai-responses",
      baseUrl: "https://api.openai.com/v1",
    },
    gemini: {
      id: "google",
      api: "google-generative-ai",
      baseUrl: "https://generativelanguage.googleapis.com/v1beta",
    },
    openRouter: {
      id: "openrouter",
      api: "openai-completions",
      baseUrl: "https://openrouter.ai/api/v1",
    },
    ollama: {
      id: "ollama",
      api: "openai-completions",
      baseUrl: "http://127.0.0.1:11434/v1",
    },
  };
export async function nativeRuntime(
  selection: CoreModel,
  host: Host,
  sessionID: string,
  signal?: AbortSignal,
) {
  const runtime = await ModelRuntime.create({
    credentials: new InMemoryCredentialStore(),
    modelsPath: null,
    allowModelNetwork: false,
  });
  const mapping = providers[selection.provider];
  if (!mapping) throw Error("Unsupported model provider");
  const fallback: Model<string> = {
    id: selection.id,
    name: selection.id,
    provider: mapping.id,
    api: mapping.api,
    baseUrl: mapping.baseUrl,
    reasoning: false,
    input: selection.supportsImages ? ["text", "image"] : ["text"],
    contextWindow: 128000,
    maxTokens: 8192,
    cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
  };
  const base =
    runtime.getProvider(mapping.id) ??
    (mapping.id === "ollama"
      ? createProvider({
          id: "ollama",
          name: "Ollama",
          models: [fallback],
          api: openAICompletionsApi(),
          auth: {
            apiKey: {
              name: "Local",
              resolve: async () => ({ auth: {}, source: "Gizmate" }),
            },
          },
        })
      : undefined);
  if (!base) throw Error("Model provider unavailable");
  const model = runtime.getModel(mapping.id, selection.id) ?? fallback;
  // Keep the native provider API, but replace ALL auth choices with the private host broker.
  // No environment/key file fallback; resolve on every inference, never persist credentials.
  runtime.registerNativeProvider({
    ...base,
    getModels: () => [
      ...base.getModels().filter((m) => m.id !== model.id),
      model,
    ],
    auth: {
      apiKey: {
        name: "Gizmate account",
        check: async () => ({ type: "api_key", source: "Gizmate" }),
        resolve: async () => {
          if (selection.provider === "ollama")
            // Pi's OpenAI-compatible transport requires an API-key-shaped
            // value even when the local Ollama server does not authenticate.
            // This is a fixed non-secret compatibility token and never reaches
            // Gizmate's credential broker.
            return { auth: { apiKey: "ollama" }, source: "Gizmate" };
          const result = await host(
            "model_auth",
            { provider: selection.provider },
            sessionID,
            signal,
          );
          const token =
            result && typeof result === "object" && !Array.isArray(result)
              ? result["accessTokenOrKey"]
              : null;
          if (typeof token !== "string" || !token)
            throw Error("Sign in to the selected model provider in Gizmate");
          return { auth: { apiKey: token }, source: "Gizmate" };
        },
      },
    },
  });
  return { runtime, model };
}

export class CoreAgent {
  private constructor(
    readonly options: CoreOptions,
    readonly session: AgentSession,
    readonly workspace: string,
    readonly directory: string,
  ) {}
  outputs: Record<string, JSONValue> | undefined;
  private active: Promise<void> | undefined;
  private controller = new AbortController();
  private maxSteps: number | undefined;
  private executedSteps = 0;
  private consumeToolStep() {
    if (this.maxSteps !== undefined && this.executedSteps >= this.maxSteps)
      throw Error(
        `Tool execution limit reached (${this.maxSteps}). Return available outputs with agent_finish; no further tools will execute.`,
      );
    this.executedSteps += 1;
  }
  static async create(options: CoreOptions): Promise<CoreAgent> {
    const key = createHash("sha256").update(options.sessionID).digest("hex");
    const directory = join(options.dataRoot, "sessions", key),
      workspace = join(directory, "workspace"),
      agentDir = join(directory, "config");
    await mkdir(workspace, { recursive: true });
    await mkdir(agentDir, { recursive: true });
    let core: CoreAgent | undefined;
    const host: Host = (method, params, id, signal) =>
      options.host(method, params, id, signal ?? core?.controller.signal);
    const bundle = options.provider
      ? {
          runtime: await ModelRuntime.create({
            credentials: new InMemoryCredentialStore(),
            modelsPath: null,
            allowModelNetwork: false,
          }),
          model: options.provider.getModels()[0]!,
        }
      : await nativeRuntime(options.model, host, options.sessionID);
    if (options.provider)
      bundle.runtime.registerNativeProvider(options.provider);
    const settingsManager = SettingsManager.inMemory({
      compaction: { enabled: true },
      retry: { enabled: false },
    });
    const resourceLoader = new DefaultResourceLoader({
      cwd: workspace,
      agentDir,
      settingsManager,
      systemPrompt:
        systemPrompt +
        (options.instruction
          ? "\n\nAgent profile:\n" + options.instruction
          : ""),
      noExtensions: true,
      noSkills: true,
      noPromptTemplates: true,
      noThemes: true,
      noContextFiles: true,
    });
    await resourceLoader.reload();
    let sessionManager: SessionManager;
    try {
      const saved = JSON.parse(
        await readFile(join(directory, "session.json"), "utf8"),
      ) as { file: string };
      if (!saved.file.startsWith(directory + "/"))
        throw Error("Invalid persisted session");
      sessionManager = SessionManager.open(saved.file, directory, workspace);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
      // Opening a real empty file makes Pi flush every user message immediately.
      // SessionManager.create defers the first write until an assistant arrives.
      const file = join(directory, "conversation.jsonl");
      try {
        await writeFile(file, "", { flag: "wx" });
      } catch (creationError) {
        if ((creationError as NodeJS.ErrnoException).code !== "EEXIST")
          throw creationError;
      }
      sessionManager = SessionManager.open(file, directory, workspace);
    }
    const empty = Type.Object({});
    const str = Type.String();
    const any = Type.Unknown();
    const nonnegativeInteger = Type.Integer({ minimum: 0 });
    const ringItem = Type.Object({
      kind: Type.Union([
        Type.Literal("empty"),
        Type.Literal("gizmo"),
        Type.Literal("folder"),
      ]),
      id: Type.Optional(str),
    });
    const shortcut = Type.Object({
      kind: Type.Union([
        Type.Literal("combo"),
        Type.Literal("doubleTap"),
        Type.Literal("mouseButton"),
        Type.Literal("trackpadTap"),
      ]),
      keyCode: nonnegativeInteger,
      modifiers: Type.Optional(nonnegativeInteger),
      keyEquivalent: Type.Optional(str),
      keyDisplay: Type.Optional(str),
    });
    const workspaceOperationSchema = Type.Union([
      Type.Object({
        op: Type.Literal("setRingSlot"),
        path: Type.Array(str),
        index: nonnegativeInteger,
        item: ringItem,
      }),
      Type.Object({
        op: Type.Literal("upsertFolder"),
        folder: Type.Object({
          id: str,
          name: str,
          icon: str,
          slots: Type.Array(ringItem),
        }),
      }),
      Type.Object({ op: Type.Literal("removeFolder"), id: str }),
      Type.Object({
        op: Type.Literal("setEdge"),
        edge: Type.Union([
          Type.Literal("top"),
          Type.Literal("left"),
          Type.Literal("right"),
        ]),
        gizmoIDs: Type.Array(str),
      }),
      Type.Object({
        op: Type.Literal("setDismissal"),
        gizmoID: str,
        dismissal: Type.Union([
          Type.Literal("pinned"),
          Type.Literal("autoHide"),
          Type.Null(),
        ]),
      }),
      Type.Object({
        op: Type.Literal("setShortcut"),
        gizmoID: str,
        shortcut: Type.Union([shortcut, Type.Null()]),
      }),
      Type.Object({
        op: Type.Literal("setOverride"),
        gizmoID: str,
        override: Type.Union([
          Type.Object({
            name: Type.Optional(str),
            icon: Type.Optional(str),
            instruction: Type.Optional(str),
            usesVoice: Type.Optional(Type.Boolean()),
            usesNotes: Type.Optional(Type.Boolean()),
          }),
          Type.Null(),
        ]),
      }),
      Type.Object({
        op: Type.Literal("setBundledEnabled"),
        gizmoID: str,
        enabled: Type.Boolean(),
      }),
    ]);
    const specs: [string, string, ReturnType<typeof Type.Object>][] = [
      ["gizmos.list", "List available gizmos and operations.", empty],
      [
        "gizmos.inspect",
        "Get exact manifest and editable package files by id.",
        Type.Object({ gizmoID: str }),
      ],
      [
        "components.list",
        "Discover native component schemas, supported bindings and events.",
        empty,
      ],
      [
        "capabilities.list",
        "Discover executor capabilities, manifest schema and permissions.",
        empty,
      ],
      [
        "gizmos.stage",
        "Validate an immutable draft package. Does not install. Supply manifest object and files mapping relative paths to text.",
        Type.Object({ manifest: any, files: Type.Record(str, str) }),
      ],
      [
        "gizmos.run",
        "Run a saved gizmo by gizmoID or preview draftID with the draft manifest gizmoID. Inputs map names to inline bindings (kind=inline, value=JSON) or artifact bindings (kind=artifact, artifact={id:ID}). Returns run and typed artifacts.",
        Type.Object({
          gizmoID: str,
          draftID: Type.Optional(str),
          operationID: Type.Optional(str),
          inputs: Type.Optional(Type.Record(str, any)),
          instanceID: Type.Optional(str),
          itemID: Type.Optional(str),
        }),
      ],
      [
        "gizmos.activate",
        "Activate an exact staged draft after a successful preview. Supply its fingerprint and the active revision you inspected; omit expectedActiveRevision only for a new gizmo.",
        Type.Object({
          draftID: str,
          fingerprint: str,
          expectedActiveRevision: Type.Optional(str),
        }),
      ],
      [
        "gizmos.delete",
        "Delete a user gizmo or disable a bundled gizmo at exact library and workspace revisions.",
        Type.Object({
          gizmoID: str,
          expectedActiveRevision: str,
          expectedWorkspaceRevision: nonnegativeInteger,
        }),
      ],
      [
        "gizmos.restore",
        "Re-enable a bundled gizmo or restore a retained user revision at the inspected workspace revision.",
        Type.Object({
          gizmoID: str,
          revision: Type.Optional(str),
          expectedWorkspaceRevision: nonnegativeInteger,
        }),
      ],
      [
        "gizmos.open",
        "Open an enabled gizmo in its normal Gizmate surface.",
        Type.Object({ gizmoID: str }),
      ],
      [
        "workspace.inspect",
        "Inspect the versioned Ring, folders, Edges, pins, shortcuts, overrides, and disabled bundled gizmos.",
        empty,
      ],
      [
        "workspace.apply",
        "Atomically apply ordered typed placement and customization operations to the exact inspected workspace revision.",
        Type.Object({
          expectedRevision: nonnegativeInteger,
          operations: Type.Array(workspaceOperationSchema),
        }),
      ],
      [
        "artifacts.list",
        "List reusable artifacts visible in this session.",
        empty,
      ],
      [
        "artifacts.read",
        "Read an artifact and its managed content. Supply id or the full reference to preserve revision and selected item path.",
        Type.Object({
          id: Type.Optional(str),
          reference: Type.Optional(
            Type.Object({
              id: str,
              revision: Type.Optional(str),
              path: Type.Optional(Type.Array(str)),
            }),
          ),
        }),
      ],
      [
        "state.read",
        "Read an app instance state and revision.",
        Type.Object({ gizmoID: str, instanceID: Type.Optional(str) }),
      ],
      [
        "state.update",
        "Update state with expectedRevision and requestID; stale writes are rejected.",
        Type.Object({
          gizmoID: str,
          instanceID: Type.Optional(str),
          expectedRevision: Type.Integer(),
          requestID: Type.Optional(str),
          value: any,
        }),
      ],
      [
        "ask_user",
        "Ask one or more short questions when a missing decision blocks progress. Each question must offer two to four nonempty choices. Wait for answers.",
        Type.Object({
          questions: Type.Array(
            Type.Object({
              question: Type.String({ minLength: 1, maxLength: 1_024 }),
              options: Type.Array(
                Type.String({ minLength: 1, maxLength: 200 }),
                { minItems: 2, maxItems: 4 },
              ),
            }),
            { minItems: 1, maxItems: 6 },
          ),
        }),
      ],
    ];
    const customTools = specs.map(([method, description, parameters]) =>
      defineTool({
        name: method.replaceAll(".", "_"),
        label: method,
        description,
        parameters,
        execute: async (_id, params, signal) => {
          if (!core) throw Error("Session unavailable");
          core.consumeToolStep();
          if (method === "artifacts.read") {
            const request = params as Record<string, unknown>;
            if (typeof request["id"] !== "string" && !request["reference"])
              throw Error("Supply an artifact id or reference");
          }
          const hostResult = await host(
            method,
            params as JSONValue,
            options.sessionID,
            signal,
          );
          const result: JSONValue =
            method === "capabilities.list"
              ? {
                  catalog: hostResult,
                  manifestSchema: gizmoWireSchemaV2 as unknown as JSONValue,
                }
              : hostResult;
          if (method === "gizmos.stage")
            options.emit({ type: "draft", value: result });
          return {
            content: [{ type: "text" as const, text: JSON.stringify(result) }],
            details: result,
          };
        },
      }),
    );
    for (const action of ["list", "read", "write", "edit"] as const)
      customTools.push(
        defineTool({
          name: "workspace_" + action,
          label: "workspace." + action,
          description:
            "Operate only within this session workspace. Paths are relative. Edit replaces one exact occurrence.",
          parameters: Type.Object({
            path: str,
            text: Type.Optional(str),
            oldText: Type.Optional(str),
          }),
          execute: async (_id, params) => {
            if (!core) throw Error("Session unavailable");
            core.consumeToolStep();
            const result = await workspaceOperation(workspace, action, params);
            return {
              content: [
                { type: "text" as const, text: JSON.stringify(result) },
              ],
              details: result,
            };
          },
        }),
      );
    customTools.push(
      defineTool({
        name: "agent_finish",
        label: "Return outputs",
        description:
          "Return all named outputs with their native JSON values, matching the output ports in the agent request.",
        parameters: Type.Object({ outputs: Type.Record(str, any) }),
        execute: async (_id, params) => {
          if (!core) throw Error("Session unavailable");
          core.outputs = params.outputs as Record<string, JSONValue>;
          options.emit({ type: "outputs", value: core.outputs });
          return {
            content: [
              {
                type: "text" as const,
                text: "Outputs recorded. End your response now.",
              },
            ],
            details: core.outputs,
          };
        },
      }),
    );
    const { session } = await createAgentSession({
      cwd: workspace,
      agentDir,
      modelRuntime: bundle.runtime,
      model: bundle.model,
      thinkingLevel: "medium",
      noTools: "builtin",
      tools: customTools.map((t) => t.name),
      customTools,
      resourceLoader,
      settingsManager,
      sessionManager,
    });
    core = new CoreAgent(options, session, workspace, directory);
    session.subscribe((event) => {
      if (
        event.type === "message_end" &&
        event.message.role === "assistant" &&
        (event.message.stopReason === "stop" || event.message.stopReason === "length")
      ) {
        const text = textContent(event.message.content);
        if (text) options.emit({ type: "text", delta: text });
      }
      if (event.type === "tool_execution_start")
        options.emit({
          type: "tool",
          id: event.toolCallId,
          name: event.toolName,
          status: "running",
        });
      if (event.type === "tool_execution_end")
        options.emit({
          type: "tool",
          id: event.toolCallId,
          name: event.toolName,
          status: event.isError ? "failed" : "completed",
          result: event.result,
        });
      if (event.type === "compaction_start" || event.type === "compaction_end")
        options.emit({ type: "compaction", status: event.type });
    });
    await core.persist();
    return core;
  }
  private async persist() {
    if (this.session.sessionFile) {
      const temporary = join(
        this.directory,
        ".session-" + randomUUID() + ".tmp",
      );
      await writeFile(
        temporary,
        JSON.stringify({ file: this.session.sessionFile }),
      );
      await rename(temporary, join(this.directory, "session.json"));
    }
  }
  async prompt(
    text: string,
    images: { type: "image"; data: string; mimeType: string }[] = [],
    maxSteps?: number,
    reasoning?: string,
  ): Promise<void> {
    if (reasoning !== undefined) {
      if (
        !isReasoningLevel(reasoning) ||
        !this.session.getAvailableThinkingLevels().includes(reasoning)
      )
        throw Error("Unsupported agent reasoning level for selected model");
      this.session.setThinkingLevel(reasoning);
    }
    if (
      maxSteps !== undefined &&
      (!Number.isInteger(maxSteps) || maxSteps < 1 || maxSteps > 100)
    )
      throw Error("Agent maxSteps must be an integer between 1 and 100");
    if (this.active) throw Error("Session already running");
    this.controller = new AbortController();
    this.outputs = undefined;
    this.maxSteps = maxSteps;
    this.executedSteps = 0;
    const budgetedText =
      maxSteps === undefined
        ? text
        : text +
          `\nThis run permits ${maxSteps} non-terminal tool executions. Failures count. agent_finish remains available at the limit to return collected outputs.`;
    const active = this.session.prompt(budgetedText, {
      images,
      expandPromptTemplates: false,
    });
    this.active = active;
    try {
      await active;
      if (this.controller.signal.aborted) throw Error("Cancelled");
      const last = this.session.messages.at(-1);
      if (last?.role === "assistant" && last.stopReason === "length")
        throw Error("The model reached its output limit. The partial answer is saved; ask it to continue or request a shorter response.");
      if (
        last?.role === "assistant" &&
        (last.stopReason === "error" || last.stopReason === "aborted")
      )
        throw Error(
          last.stopReason === "aborted"
            ? "Cancelled"
            : (last.errorMessage ?? "Model request failed"),
        );
      this.emitUsage();
    } finally {
      this.active = undefined;
      await this.persist();
    }
  }
  async steer(text: string) {
    await this.session.steer(text);
  }
  async cancel() {
    this.controller.abort();
    await this.session.abort();
  }
  capabilities(): CoreAgentCapabilities {
    const model = this.session.model;
    return {
      model: {
        provider: this.options.model.provider,
        id: model?.id ?? this.options.model.id,
        supportsImages:
          model?.input.includes("image") ??
          this.options.model.supportsImages ??
          false,
      },
      reasoning: {
        selected: this.session.thinkingLevel,
        available: [...this.session.getAvailableThinkingLevels()],
      },
    };
  }
  async tune(request: CoreAgentTune): Promise<CoreAgentCapabilities> {
    if (this.active) throw Error("Session already running");
    this.controller = new AbortController();
    if (request.model) await this.setModel(request.model);
    if (request.reasoning !== undefined) {
      if (
        !isReasoningLevel(request.reasoning) ||
        !this.session
          .getAvailableThinkingLevels()
          .includes(request.reasoning)
      )
        throw Error("Unsupported agent reasoning level for selected model");
      this.session.setThinkingLevel(request.reasoning);
    }
    await this.persist();
    return this.capabilities();
  }
  private async setModel(selection: CoreModel) {
    if (
      selection.provider === this.options.model.provider &&
      selection.id === this.session.model?.id
    ) {
      this.options.model = selection;
      return;
    }
    if (this.options.provider)
      throw Error("The injected provider cannot switch models");
    const bundle = await nativeRuntime(
      selection,
      this.options.host,
      this.options.sessionID,
      this.controller.signal,
    );
    const provider = bundle.runtime.getProvider(bundle.model.provider);
    if (!provider) throw Error("Model provider unavailable");
    this.session.modelRuntime.registerNativeProvider(provider);
    await this.session.setModel(bundle.model);
    this.options.model = selection;
  }
  usage(): CoreAgentUsage {
    const stats = this.session.getSessionStats();
    const hasSessionUsage =
      stats.assistantMessages > 0 ||
      stats.tokens.total > 0 ||
      stats.cost > 0;
    return {
      context: this.session.getContextUsage() ?? null,
      session: hasSessionUsage
        ? {
            inputTokens: stats.tokens.input,
            outputTokens: stats.tokens.output,
            cacheReadTokens: stats.tokens.cacheRead,
            cacheWriteTokens: stats.tokens.cacheWrite,
            cost: stats.cost,
          }
        : null,
      providerLimits: { state: "unavailable" },
    };
  }
  private emitUsage() {
    this.options.emit({ type: "usage", value: this.usage() });
  }
  async compact(): Promise<CoreAgentUsage> {
    if (this.active) throw Error("Session already running");
    await this.session.compact();
    await this.persist();
    const usage = this.usage();
    this.options.emit({ type: "usage", value: usage });
    return usage;
  }
  async dispose() {
    await this.cancel();
    this.session.dispose();
  }
  transcript(): { role: string; text: string }[] {
    return this.session.messages.flatMap((message) => {
      if (message.role !== "user" && message.role !== "assistant") return [];
      if (message.role === "assistant" && message.stopReason !== "stop" && message.stopReason !== "length")
        return [];
      const text = textContent(message.content);
      return [{ role: message.role, text }];
    });
  }
}

const reasoningLevels = [
  "off",
  "minimal",
  "low",
  "medium",
  "high",
  "xhigh",
  "max",
] as const;
type CoreReasoningLevel = (typeof reasoningLevels)[number];
function isReasoningLevel(value: string): value is CoreReasoningLevel {
  return (reasoningLevels as readonly string[]).includes(value);
}

function textContent(
  content: string | readonly { type: string; text?: string }[],
): string {
  return typeof content === "string"
    ? content
    : content
        .filter((block) => block.type === "text" && typeof block.text === "string")
        .map((block) => block.text!)
        .join("");
}

export async function workspaceOperation(
  root: string,
  action: "read" | "write" | "edit" | "list",
  params: { path: string; text?: string; oldText?: string },
): Promise<JSONValue> {
  if (
    isAbsolute(params.path) ||
    params.path.split(/[\\/]/).includes("..") ||
    params.path.includes("\\")
  )
    throw Error("Workspace path must be relative without traversal");
  const canonicalRoot = await realpath(root);
  const target = resolve(canonicalRoot, params.path);
  // lstat distinguishes a dangling symlink from a missing ordinary path.
  // Reject links at every segment: checking realpath and falling back to an
  // existing ancestor would otherwise allow writeFile to follow a dangling leaf.
  let segmentPath = canonicalRoot;
  for (const segment of relative(canonicalRoot, target).split("/")) {
    if (!segment) continue;
    segmentPath = join(segmentPath, segment);
    try {
      if ((await lstat(segmentPath)).isSymbolicLink())
        throw Error("Workspace symlink paths are not allowed");
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    }
  }
  if (action === "list")
    return (await readdir(target, { withFileTypes: true })).map((e) => ({
      name: e.name,
      directory: e.isDirectory(),
    }));
  if (action === "read") {
    if ((await stat(target)).size > 2000000)
      throw Error("Workspace file exceeds 2 MB");
    return await readFile(target, "utf8");
  }
  if (
    typeof params.text !== "string" ||
    Buffer.byteLength(params.text) > 2000000
  )
    throw Error("Write requires text up to 2 MB");
  let contents = params.text;
  if (action === "edit") {
    const old = params.oldText;
    if (!old) throw Error("Edit requires oldText");
    if ((await stat(target)).size > 2000000)
      throw Error("Workspace file exceeds 2 MB");
    const current = await readFile(target, "utf8");
    if (current.split(old).length !== 2)
      throw Error("oldText must match exactly once");
    contents = current.replace(old, () => contents);
    if (Buffer.byteLength(contents) > 2000000)
      throw Error("Edited workspace file exceeds 2 MB");
  }
  await mkdir(dirname(target), { recursive: true });
  await writeFile(target, contents);
  return { path: params.path, bytes: Buffer.byteLength(contents) };
}
