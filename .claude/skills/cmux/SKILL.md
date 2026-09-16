---
name: cmux
description: Drive cmux, the terminal this session runs in. Open panes to the right of the main one, launch claude-2025 / claude-2026 / claude-2027 or codex in them with Gizmate's MCP attached, type into them, read their screen, close them. Use for any "test the app through an agent" loop, whenever asked to open, close or manage panes, and when a Claude account hits its usage limit and the work should move to another one.
---

# cmux

This session is a pane inside cmux (`/Applications/cmux.app`, CLI `cmux`, socket
`~/.local/state/cmux/cmux.sock`). Window > workspace (sidebar tab) > pane (split)
> surface (tab inside a pane). Commands take refs like `pane:8` / `surface:23`.
Prefix every call with `CMUX_QUIET=1` or old command names print a notice.

## Layout rule

The main pane, the one this session runs in, stays leftmost and untouched.
Everything you open goes to its right, and you close what you opened.

- `cmux identify --json` → `.caller.surface_ref` is you. Never `close-surface`,
  `split-off` or `move-surface` that one.
- New panes: `--direction right --focus false`. Never `up`/`down`: that splits a
  column, and the user reads panes as columns.
- The user often has a second Claude of their own in a pane to the right. Do not
  type into a surface you did not create. `cmux tree` shows titles, so check.

## Commands (verified on cmux 0.64.22, 2026-09-16)

```sh
CMUX_QUIET=1 cmux tree                                          # whole layout, ◀ here = you
CMUX_QUIET=1 cmux new-pane --direction right --focus false      # → OK surface:30 pane:22 workspace:5
CMUX_QUIET=1 cmux send --surface surface:30 "text"              # types text, no Enter
CMUX_QUIET=1 cmux send-key --surface surface:30 enter           # enter, escape, ctrl+c, y ...
CMUX_QUIET=1 cmux read-screen --surface surface:30 --lines 40   # bottom N rows, blank rows count
CMUX_QUIET=1 cmux read-screen --surface surface:30 --scrollback --lines 200 | grep -v '^\s*$' | tail -40
CMUX_QUIET=1 cmux rename-tab --surface surface:30 "test: claude-2027"
CMUX_QUIET=1 cmux close-surface --surface surface:30            # closes the pane when it was the last surface
```

Two traps, both measured:

- `read-screen` on a pane nothing has been typed into fails with
  `internal_error: Failed to read terminal text` for as long as you wait. One
  `send-key enter` wakes it; read after that.
- `--command` exists only on `new-workspace` in this version. On `new-pane` it
  is silently dropped, so the launch line goes in with `send` + `send-key enter`,
  about a second apart so the TUI sees a paste. The pane runs an interactive
  zsh, so the `claude-20xx` aliases from `~/.zshrc` work there.

## Agents

| Command       | What it is                                                                  |
| ------------- | --------------------------------------------------------------------------- |
| `claude-2025` | Claude Code, `CLAUDE_CONFIG_DIR=~/.claude-2025`                             |
| `claude-2026` | Claude Code, `~/.claude-2026`, own OAuth token                              |
| `claude-2027` | Claude Code, `~/.claude-2027`, own OAuth token                              |
| `codex`       | OpenAI Codex CLI; `codex exec "<task>"` is the non-interactive form         |

The three Claudes are three accounts with separate usage limits. The status
line at the bottom of a Claude pane shows `Hourly` / `Weekly` bars; when one is
near full, or the session answers with a limit error, start the next request
in another account. They are aliases, so they exist only in the pane's zsh,
not in this session's Bash tool; from here, spell it out:
`CLAUDE_CONFIG_DIR="$HOME/.claude-2025" claude ...`.

## Attach Gizmate to the agent

Gizmate is an MCP server on `~/Library/Application Support/Gizmate/mcp.sock`;
`.build/debug/gizmo mcp` is the stdio shim. Pass it per launch so nothing is
written to the account's config and the account's other servers are skipped:

```sh
G="$PWD/.build/debug/gizmo"
MCP="--strict-mcp-config --mcp-config '{\"mcpServers\":{\"gizmate\":{\"command\":\"$G\",\"args\":[\"mcp\"]}}}'"
CMUX_QUIET=1 cmux send --surface surface:30 "claude-2027 $MCP"
```

`/mcp` inside that Claude then lists `gizmate · ✔ connected · 16 tools`. Codex
already has `gizmate` registered in `~/.codex/config.toml`, so plain `codex`
in a pane sees it. Preconditions, both cheap to check:

- `pgrep -x Gizmate` must find the app, or the shim has no socket.
- `swift build` once, so `.build/debug/gizmo` exists; `swift run Gizmate` builds
  only the app.

## The loop

```sh
S=$(CMUX_QUIET=1 cmux new-pane --direction right --focus false | awk '{print $2}')
sleep 2; CMUX_QUIET=1 cmux send-key --surface "$S" enter                       # wake read-screen
until CMUX_QUIET=1 cmux read-screen --surface "$S" --lines 3 2>/dev/null | grep -q '%'; do sleep 1; done
CMUX_QUIET=1 cmux send --surface "$S" "claude-2027 $MCP"; sleep 1; CMUX_QUIET=1 cmux send-key --surface "$S" enter
until CMUX_QUIET=1 cmux read-screen --surface "$S" --lines 12 2>/dev/null | grep -q '❯'; do sleep 1; done
CMUX_QUIET=1 cmux send --surface "$S" "<request>"; sleep 1; CMUX_QUIET=1 cmux send-key --surface "$S" enter
sleep 30; CMUX_QUIET=1 cmux read-screen --surface "$S" --scrollback --lines 200 | grep -v '^\s*$' | tail -40
CMUX_QUIET=1 cmux send --surface "$S" "/exit"; sleep 1; CMUX_QUIET=1 cmux send-key --surface "$S" enter
sleep 3; CMUX_QUIET=1 cmux close-surface --surface "$S"
```

1. `swift build`, then restart the app per CLAUDE.md ("Restart the app after
   changes"). Restart the app **before** opening the agent pane: killing Gizmate
   kills the socket and an already-open agent loses the server.
2. Open the pane and launch the agent (first five lines above).
3. If a question is on screen (trust this folder, approve a tool), answer it
   with `send` / `send-key`. Claude's own `/mcp` screen needs `escape` before
   anything else is typed.
4. Send the request, wait, read the scrollback. Read what the agent actually
   called and what came back, not just the last line.
5. `/exit`, `close-surface`. `cmux tree` should look like it did before.
6. Fix what you found, go to 1.

Never leave a test pane open when the task ends, and never open a second one
for the same request while the first is still answering.
