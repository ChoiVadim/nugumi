# Connected agents get the person's access to Settings

**Date:** 2026-09-16
**Status:** Implemented 2026-09-16
**Scope:** Two host methods, `settings.inspect` and `settings.apply`, exposed over MCP as `settings_inspect` / `settings_apply`, covering every value on the settings pages General, Models, Providers, Shortcuts, Style, Languages, About you, Dictionary and Snippets.

## 1. Problem

"Use that model", "switch the style to casual", "add this about me", "add a snippet for my address" are sentences a person says to the agent they already run. Today the agent can build and place gizmos over MCP but cannot touch a single setting, so each of those requests fails for no reason the person can see: the value is one click away in a window the agent cannot reach. CLAUDE.md records the decision ("The agent has the person's access, Settings included"); this is its shape.

## 2. Decisions

1. **One inspect/apply pair, shaped like the workspace pair.** `settings_inspect` returns every value with its type and, where the set is closed, its allowed values, under one revision. `settings_apply` takes ordered typed operations at an expected revision and returns the new revision and values. Nothing is a separate tool per page.
2. **The revision is a fingerprint of the snapshot, not a counter.** Settings are written from many places (the window, the status-bar menu, a credential sheet, the About you editor), and a counter would have to be threaded through all of them or miss some. The revision is the first 16 hex characters of the SHA-256 of the canonical `pages` document: the values, not the option lists, so a model turning ready does not move it (tester1 round 3 read two revisions a second apart with nothing changed). Any change of a value anywhere, by anyone, changes it; a stale apply is rejected with both revisions and the call to make, exactly as `workspace_apply` does.
3. **Secrets are write-only.** `setCredential` stores an API key; inspect reports `"set"` or `"not set"` and never the key. A subscription provider (Codex, Claude Code) signs in through OAuth on the Mac and cannot be set from a string: apply says so and names the page.
4. **Read and write through the bridge contract.** `GizmateSettingsBridge` already mirrors every page as a `SettingsSnapshot` and writes through `SettingsIntent`, so the window and the agent see the same values by construction. The window's bridge dies with the window, so the app owns a second, long-lived bridge for agents (`GizmateApp.agentSettingsBridge`) over the same `SettingsHost`. A value a page shows that the snapshot does not carry is added to the snapshot, never read from UserDefaults inside the tool. Writes that today exist only as interactive intents (recording a shortcut, an open panel for an app, a credential sheet) get value-taking siblings: `setShortcut`, `setToolShortcut`, `addApp`, `setCredential`, `clearCredential`, `setAboutYou`.
5. **An apply that changes anything refreshes every bridge.** After applying, the agent bridge posts `.settingsChangedByBridge`; every bridge re-reads the host, so an open Settings window shows the change without a click.
6. **Every error names the field, the expected value and the next call.** Same rule as the rest of the MCP surface.
7. **Not exposed, on purpose:** `resetSettings` and `quit` (both confirm with a modal), Insights and Help (nothing to set), the Ollama install/launch/pull actions (a runtime setup flow, not a setting; they stay on the page).

## 3. `settings_inspect`

Arguments: none. Result:

```json
{
  "revision": "5f2a9c1e0b7d4a3c",
  "options": {
    "models":    [{"id":"gemma4","name":"Gemma 4 (vision)","provider":"Ollama (local)","ready":true,"vision":true,"scopes":["fast","standard","deep"]}, …],
    "languages": [{"id":"ko","name":"Korean"}, …]
  },
  "pages": {
    "general":   { "selectionDisplayMode": {"value":"floatingBar","type":"enum","options":["floatingBar","off"]},
                   "floatingDefaultMode":  {"value":"translate","type":"enum","options":["translate","smartReply"]},
                   "invisibilityEnabled":  {"value":false,"type":"boolean"},
                   "notesAccessEnabled":   {"value":true,"type":"boolean"},
                   "launchAtLogin":        {"value":false,"type":"boolean","available":true} },
    "models":    { "fastModel":     {"value":"gemma4","type":"model","scope":"fast"},
                   "fastThinking":  {"value":"low","type":"enum","options":["low","medium","high"]},
                   "standardModel": …, "standardThinking": …, "deepModel": …, "deepThinking": … },
    "providers": { "openAI":    {"value":"not set","type":"secret","auth":"apiKey"},
                   "openAICodex": {"value":"set","type":"secret","auth":"oauth"}, … },
    "shortcuts": { "translateSelection": {"value":{"kind":"combo","keyCode":17,"modifiers":786432,"keyEquivalent":"t","keyDisplay":"T","display":"⌃⌥T"},"type":"shortcut","default":{…}}, …,
                   "gizmos": {"value":{"<gizmo uuid>":{…}},"type":"shortcuts"} },
    "style":     { "personalMessagesStyle": {"value":"casual","type":"enum","options":["formal","polite","casual"]},
                   "personalMessagesApps":  {"value":[{"bundleID":"com.apple.MobileSMS","name":"Messages"}],"type":"apps"}, … per category },
    "languages": { "targetLanguage":         {"value":"ko","type":"language"},
                   "draftTargetLanguage":    …, "writingToggleAlternate": … },
    "aboutYou":  { "text": {"value":"…","type":"text","maxLength":1000} },
    "dictionary":{ "terms":    {"value":[{"id":"<uuid>","term":"Gizmate"}],"type":"list"} },
    "snippets":  { "snippets": {"value":[{"id":"<uuid>","trigger":"addr","value":"…"}],"type":"list"} }
  }
}
```

Every cell is `{value, type, …}`. `type` is one of `boolean`, `enum`, `model`, `language`, `text`, `secret`, `shortcut`, `shortcuts`, `apps`, `list`. An `enum` cell carries its few `options`. The two long lists come once, under `options`: a `model` cell takes the `id` of a model whose `scopes` include the cell's `scope`, and a `language` cell the `id` of a language. They used to sit in every cell, which made one inspect 92.7K characters (every model three times). What each slot drives: `fastModel` runs every prompt gizmo and the shipped text actions; `standardModel` runs Ask and the screen tools, so only vision models fill it; `deepModel` runs nothing since the builder was removed.

## 4. `settings_apply`

Arguments: `expectedRevision` (string, from inspect) and `operations` (ordered array). All operations are checked first, then applied in order; the result is `{revision, pages}`, the inspect document without `options`. Operations:

| op | fields | what it does |
| --- | --- | --- |
| `set` | `page`, `key`, `value` | Sets a `boolean`, `enum` or `text` cell. Unknown page or key names the ones that exist; a value outside `options` names them. Choosing a cloud model whose provider has no credential is refused and names `setCredential`. |
| `setShortcut` | `action`, `shortcut` | `shortcut` is `{kind:"combo", keyCode, modifiers, keyEquivalent, keyDisplay}`, `{kind:"doubleTap", modifiers}`, `{kind:"mouseButton", button}` or `{kind:"trackpadTap", fingers}`, or `null` to restore the default. |
| `setGizmoShortcut` | `gizmoID`, `shortcut` | The same for a gizmo; `null` clears it. |
| `resetShortcuts` | | The page's Reset button. |
| `addApp` | `category`, `bundleID`, `name`? | Assigns an installed app to a Style category; `name` defaults to the app's name on disk. |
| `removeApp` | `bundleID` | The strip's remove. |
| `setCredential` | `provider`, `apiKey` | Stores the key; write-only. Refused for an OAuth provider. |
| `clearCredential` | `provider` | Signs out or removes the key. |
| `addSnippet` | `trigger`, `value` | |
| `updateSnippet` | `id`, `trigger`?, `value`? | |
| `removeSnippet` | `id` | |
| `addTerm` | `term` | Dictionary. |
| `updateTerm` | `id`, `term` | |
| `removeTerm` | `id` | |

Stale write: `Settings are at revision "ab12…", not "cd34…". Call settings_inspect and retry with its revision as expectedRevision.`

## 5. Wiring

- `GizmateSettingsBridge+Agent.swift` holds `inspect()` and `apply(expectedRevision:operations:)`. The bridge is the only reader and writer.
- `GizmoHostTools` takes an optional `settings: GizmateSettingsBridge?`; `settings.*` without one throws "Settings are not available in this process". `GizmateApp` passes `agentSettingsBridge`.
- `MCPToolCatalog` gains the two entries in the same commit as each host arm (the parity test would fail otherwise); `MCPOperationRisk` marks inspect `read` and apply `reversibleWrite`; the `initialize` instructions mention the pair.
- `SettingsIntent` gains `setShortcut`, `setToolShortcut`, `addApp`, `setCredential`, `clearCredential`, `setAboutYou`; `GizmateApp.performSettingsIntent` implements them through the same code paths the pages use.

## 6. Tests

`AgentSettingsAccessTests` builds a bridge over an in-memory `SettingsHost` stub that applies intents to a `SettingsSnapshot`, keeps credentials in a set, and owns a `SnippetsStore` on its own defaults suite:

- inspect covers every page in `MainWindowSection.settingsGroups` that has values, and every cell has `value` and `type`;
- a successful apply changes what the snapshot the page reads shows, and the revision moves;
- a stale apply is rejected with both revisions and the call to make, and changes nothing;
- a secret round trip: `setCredential` then inspect says `"set"`, and the key appears nowhere in the document; `clearCredential` returns it to `"not set"`.
