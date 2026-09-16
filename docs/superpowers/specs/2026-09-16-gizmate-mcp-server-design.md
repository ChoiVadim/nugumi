# Gizmate as an MCP Server

**Date:** 2026-09-16  
**Status:** Implemented 2026-09-16; the Home chat was removed in the same step at the user's request
**Scope:** Expose the V2 gizmo host tools to external agents over the Model Context Protocol, ship a stdio shim, and a settings page that connects Claude Code, Codex, or any MCP client. The in-app Home chat stays untouched in this step.

## 1. Problem

Gizmate owns an agent harness: a Node sidecar on `pi-agent-core`, a Home chat with model picker, reasoning effort, permission modes, usage, OAuth brokers for two subscription engines, model discovery for five API-key providers, context compaction, and a question sheet. Every one of those is a feature Claude Code and Codex already have, improve weekly, and that the people who use Gizmate already pay for. The model-catalog defect fixed on 2026-09-16 (the chat's picker reading a curated floor while Settings read discovery) is typical of what maintaining that layer costs.

What Gizmate does that no harness does is the runtime: the ring, the edges, native actions from a closed catalog, a sandboxed Python worker, and permissions bound to its own bundle. The harness is replaceable; the runtime is the product.

The decision: Gizmate becomes an MCP server plus runtime. The conversation happens in whatever agent the user already runs, and the things it makes land in Gizmate.

## 2. Product Decisions

1. Gizmate is an MCP server. The tool surface is exactly `GizmoHostTools.handle`: sixteen host methods, exposed under the names the model already learned (`gizmos_stage`, `workspace_apply`, …).
2. The host tools are the same for every caller. An external harness gets nothing the Home agent does not have, and vice versa. There is no second tool surface.
3. External harnesses share one session, `mcp`. A draft staged from Claude Code is previewable from Codex or after a restart. All harnesses are the same user on the same Mac.
4. Gizmate applies no risk policy to MCP calls, and asks no consent of its own for them. The harness already asks the user before each tool call, or the user chose an auto mode there; tools advertise their risk through MCP annotations. A harness that can run a gizmo's code through its own shell with the same access has already been answered, so Gizmate's "Allow <gizmo>?" card would ask the same question a second time, once per staged draft. Decided 2026-09-16: `gizmos_run` and `gizmos_activate` from the `mcp` session record the package's requested capabilities as approved (the same `GizmoPackagePermission` file the card writes after Allow) before running, so no card is shown then, and none on a later ring or edge run of those bytes. Every other path keeps the card. The Python runtime install prompt stays: it is a download, not a consent.
5. Consent that a harness triggers must be seen. A consent alert raised by a background call brings Gizmate to the front.
6. The rules travel with the server. The `initialize` response carries the workflow and the authoring constraints; the harness installs nothing.
7. The shim is a separate tiny executable, `gizmo`, not the app binary. A harness that spawns the app binary as its stdio child would put N AppKit processes on the machine and `pkill -x Gizmate` would kill every harness's shim.
8. Connecting a harness runs that harness's own registration command, from Home or from the pasted line; Gizmate never edits `~/.claude.json` or `~/.codex/config.toml` by hand.
9. The Home chat is removed in this step after all: Home is the one line you give your agent (`Run ~/.local/bin/gizmo setup`) and the server's status. The Node sidecar went the same day, and the `agent` gizmo kind that ran through it — a gizmo that is itself an agent was the in-app harness wearing a costume. The builder eval that ran through the sidecar is gone with it; there is no automated build eval today. Native preview and placement for headless builds remain a separate plan.
10. Tool descriptions exist twice until step 4 deletes the sidecar: in `ToolAgent/src/core-agent.ts` and in `MCPToolCatalog`. Accepted; a parity test keeps the Swift catalog aligned with `GizmoHostTools` dispatch, which is the source of truth.

## 3. Transport

The app listens on a Unix domain socket at `GizmatePaths.root/mcp.sock` (`~/Library/Application Support/Gizmate/mcp.sock` by default). Each connection is one MCP session speaking newline-delimited JSON-RPC 2.0, the same framing as MCP's stdio transport.

`gizmo mcp [--socket PATH]` is the stdio shim: it connects to the socket and pumps stdin to the socket and the socket to stdout. Every harness speaks stdio; the app cannot be a stdio child because it is already running. Codex ships `codex-stdio-to-uds` for exactly this pattern.

Socket rules:

- Created with mode 0600. Each accepted peer's uid must equal the app's (`getpeereid`); otherwise the connection is closed.
- `SO_NOSIGPIPE` on every connection; a peer that disconnects mid-write yields `EPIPE`, never a signal.
- Reads are non-blocking on a main-queue `DispatchSource`. Writes go through a private serial queue per connection so a stalled peer never blocks the UI.
- Before binding, the server probes the existing path with `connect()`. Success means another Gizmate is serving; the server reports `failed("Another Gizmate is already serving MCP at …")` and does not steal the socket. `ECONNREFUSED` or `ENOENT` means the file is stale; it is unlinked and replaced.
- `sun_path` is 104 bytes. A longer path is reported as a failure before any syscall. `GIZMATE_DATA_ROOT` users with long paths see the reason on the settings page.
- A single line longer than 4 MiB (twice `GizmoProtocolLimitsV2.maxDocumentBytes`) closes the connection.
- Each request runs in its own task keyed by its id. `notifications/cancelled` cancels that task and its reply is dropped. `GizmoHostTools.handle` checks cancellation and `GizmoPlatform.run` records a cancelled preview as failed, so nothing else is needed.
- EOF on the read side means one of two things, and a zero-byte `send` tells them apart. A peer that is gone (a harness that quit; `EPIPE`) has its in-flight work cancelled. A peer that only shut its write side (`printf … | gizmo mcp`, or the shim after stdin EOF) is still waiting for replies: reading stops, in-flight requests finish and are answered, then the connection closes. A reply that cannot be delivered also proves the peer is gone and cancels the rest.
- A connection whose peer closed before it was even accepted (another Gizmate's liveness probe) is dropped at accept: `SO_NOSIGPIPE` cannot be set on it, and a send to it would raise `SIGPIPE`.
- `stop()` closes every connection and unlinks the socket. The app calls it in `applicationWillTerminate`.

Protocol subset:

| Method                      | Behavior                                                                                                                                                                                                                                                       |
| --------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `initialize`                | Echoes the requested `protocolVersion` if supported (`2024-11-05`, `2025-03-26`, `2025-06-18`, `2025-11-25`), else the latest. `capabilities: {tools: {listChanged: false}}`, `serverInfo: {name: "gizmate", version}`, `instructions`.                        |
| `notifications/initialized` | Ignored.                                                                                                                                                                                                                                                       |
| `ping`                      | `{}`.                                                                                                                                                                                                                                                          |
| `tools/list`                | The catalog. `cursor` is ignored; `nextCursor` is never set.                                                                                                                                                                                                   |
| `tools/call`                | Maps the tool name to its host method, passes `arguments` verbatim as params (missing means `{}`), returns `content: [{type: "text", text: <JSON>}]`. Results are text-only: `gizmos_list` returns an array, so `structuredContent` cannot be added uniformly. |
| anything else               | `-32601`.                                                                                                                                                                                                                                                      |

There is no `initialize` gate: a hand-written `nc` session may call `tools/list` directly.

## 4. Sessions and Authorization

`GizmoHostTools` keys grants (attached artifacts, staged drafts) by `sessionID` and persists them. The Home chat is `home`; saved agent gizmos are `gizmo:<id>:<revision>:<run>`; every MCP connection is `mcp`.

`requireLibraryManagement` becomes a named set, `GizmoHostTools.libraryManagementSessions = ["home", "mcp"]`. A saved agent gizmo still cannot activate, delete, restore, or apply workspace operations.

Every MCP call runs inside `gizmoAgentPermissionOwners.withOwner(for: "mcp")`, which binds a nil owner window. Consent for the `mcp` session happens in the harness, not here: `GizmoHostTools` records the package's requested capabilities as approved before a `gizmos.run` or after a `gizmos.activate`, so `authorizeGizmo` finds nothing missing and shows no card, for that call and for the person's later ring or edge runs of the same bytes. The runtime-install prompt is the one app-modal alert an MCP call can still raise; it gains `NSApp.activate(ignoringOtherApps: true)` before `showModal()`, a no-op when Gizmate is already frontmost.

Two concurrent calls that both need the install prompt nest `NSApp.runModal`. AppKit tolerates this; it is not addressed here.

## 5. Tool Catalog

Sixteen tools, one per host method, named by replacing `.` with `_`. Descriptions and parameter schemas are ported from the sidecar's `specs` table. Differences from the sidecar:

- `ask_user` is not exposed. The harness has its own way to ask.
- `workspace_list`, `workspace_read`, `workspace_write`, `workspace_edit` are not exposed. They operate on the sidecar's private workspace; a harness has real file tools, and `gizmos_stage` takes file contents inline.
- `agent_finish` is not exposed; it belongs to the agent runtime.
- `state_update` drops `requestID`, which the sidecar advertised and the host ignores.
- `capabilities_list` is wrapped as `{catalog, manifestSchema}`, as the sidecar does, using `GizmoWireSchemaV2.json`, a Swift constant that `Scripts/generate-gizmo-protocol.py` now emits beside the TypeScript one.

Annotations come from `AgentCoreOperationRisk.forHostMethod`: `.read` sets `readOnlyHint`, `.destructive` sets `destructiveHint`, every tool sets `openWorldHint: false`.

`initialize.instructions` states the workflow: read `capabilities_list` and `components_list` before authoring; `gizmos_stage` validates without installing; `gizmos_run` with `draftID` is the preview that activation requires; `gizmos_activate` needs the draft's `fingerprint` and the inspected `activeRevision`; placement is `workspace_inspect` then `workspace_apply` at `expectedRevision`; consent alerts appear on the user's Mac; decisions the manifest does not settle are asked in the harness's own chat; manifest fields are never invented.

Errors: `-32602` only for an unknown tool name or non-object `arguments`. Everything `handle` throws becomes `isError: true` with `MCPSession.errorText`, which unwraps `DecodingError` into its coding path and `debugDescription` (so "Unknown V2 field: foo" reaches the harness rather than "The data couldn't be read"), maps `CancellationError` to "Cancelled", and otherwise uses `localizedDescription`.

## 6. CLI Shim

Product `gizmo`, target `GizmoCLI`, Foundation only. It does not link the app and does not touch `GizmatePaths`, whose initializer seeds and creates directories. Its default socket path is `$GIZMATE_DATA_ROOT` or `~/Library/Application Support/Gizmate`, plus `mcp.sock`.

- `gizmo mcp [--socket PATH]`: connect, pump both directions, exit 0 when either side closes. stdin EOF sends `shutdown(SHUT_WR)` and drains the socket.
- Only protocol bytes reach stdout. Diagnostics go to stderr.
- Exit 1 with "Gizmate is not running (no socket at PATH). Open Gizmate and try again." on `ENOENT` or `ECONNREFUSED`. Exit 2 on a usage error.

Packaging: `Contents/MacOS/gizmo`, signed individually with the hardened runtime before the app seal, in both `Scripts/build-app-bundle.sh` and `Scripts/build-core-preview.sh`. In `swift run` mode the shim is the sibling of the app executable; `swift run Gizmate` builds only the app, so the page reports a missing shim and the dev loop is `swift build && swift run Gizmate`.

## 7. Home

Home (`MainWindowSection.home`) is the front door and it is one line:

> Run ~/.local/bin/gizmo setup

The app keeps `~/.local/bin/gizmo` linked to its own shim on every launch (`MCPShimLink`), so the line is identical on every Mac and survives a moved or rebuilt app; when the link cannot be made the line falls back to the absolute shim path, and an isolated data root appends `--socket <path>`. `gizmo setup` resolves the link and prints, for the agent: what Gizmate is, the registration for Claude Code (`claude mcp add --scope user gizmate -- "<binary>" mcp`), for Codex (`codex mcp add gizmate -- "<binary>" mcp`), the `mcpServers` JSON for every other client, then "reload, call `capabilities_list`, tell the user you are connected". Under the line: a Copy button and one status line (waiting / N agents connected / the failure reason). Nothing else is on the page: the per-harness Connect rows and the helper text of the first version were words a person had to read before pasting, and the pasted line already does what they did.

## 8. Error and Recovery Behavior

- Server start failure is a published state on the settings page and an `NSLog`, never swallowed.
- A harness disconnect cancels its in-flight work; Gizmate keeps running.
- Killing Gizmate ends every shim with EOF; the harness reports the server as disconnected; the next launch replaces the stale socket.
- A second Gizmate (a `swift run` build beside the installed app) does not take over the socket; it reports the conflict.

## 9. Verification

Unit tests: the schema constant equals `Schemas/gizmo-v2.schema.json`; every catalog method dispatches in `GizmoHostTools` and a fake method does not; annotations per risk; the JSON-RPC dispatcher's handshake, version fallback, tool mapping, error classes and id echo; the socket server's round trip, non-blocking dispatch, stale-socket replacement, live-socket refusal, oversize line, and unlink on stop; the shim's round trip and not-running exit; the registration argument arrays; navigation groups.

Live: `swift run Gizmate`, then a `printf | nc -U` session and the same through `.build/debug/gizmo mcp`; `claude mcp add` and a full stage, preview, activate, place cycle from Claude Code; the same from Codex; the bundle built and `codesign --verify --deep --strict` passing.

## 10. Completion Criteria

1. Claude Code and Codex list sixteen Gizmate tools and can build, preview, activate, and place a gizmo without touching Gizmate's window, except to answer a consent alert that Gizmate brings to the front.
2. The Home chat still builds a gizmo; `Scripts/tool-eval.sh` is unchanged.
3. `swift test` is green, including a parity test that fails when `GizmoHostTools` gains a method the catalog lacks.
4. The DMG contains a signed `gizmo` beside the app binary.
