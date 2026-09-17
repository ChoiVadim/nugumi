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

The user keeps a default layout with named tabs: `main` (this session,
leftmost) and `dev1`, `dev2`, `tester1`, `tester2` to its right. Names are
pinned with `rename-tab`, so they do not change when an agent runs inside,
and they are roles (CLAUDE.md "Panes and roles"): `main` dispatches and
watches and never takes a task itself, devs implement, testers test through
MCP and write reports. Refer to panes by name ("tester2 found it"). It is the
user's layout; never `close-surface` any of them, and do not move them.

- `cmux identify --json` → `.caller.surface_ref` is you. Never close, split
  off or move that one.
- A pane is **free** when the last non-blank line of its `read-screen` ends
  with `%`: an idle zsh prompt. A running agent's screen ends with its own
  status line, so it never matches. Walk the panes of the role you need
  (`dev1 dev2` or `tester1 tester2`) and take the first free one; the user
  may be using any of them, so a taken `dev1` and a free `dev2` is normal.
- Only when no pane is free: `new-pane --direction right --focus false`, and
  close that one when done. Never `up`/`down`: that splits a column.
- Done means the agent got `/exit` and the pane is back at its `%` prompt, so
  the next task finds it free again.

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

Three traps, all measured:

- A long `send` reaches the agent cut in the middle (dev1 quoted its task
  back as `…the '3 agents connected' li[…]hot before you commit` and did
  the short reading). Anything longer than two sentences goes in a file
  under the scratchpad `tasks/` folder, and the `send` is one line: `Read
  <path> and do it.`

- `read-screen` on a pane nothing has been typed into fails with
  `internal_error: Failed to read terminal text` for as long as you wait. One
  `send-key enter` wakes it; read after that.
- `--command` exists only on `new-workspace` in this version. On `new-pane` it
  is silently dropped, so the launch line goes in with `send` + `send-key enter`,
  about a second apart so the TUI sees a paste. The pane runs an interactive
  zsh, so the `claude-20xx` aliases from `~/.zshrc` work there.

- `codex` may update itself on launch ("Update ran successfully! Please
  restart Codex.") and exit. Wait for its prompt (`› Ask Codex`), never a
  fixed number of seconds, and if the pane is back at `%`, launch again.
  Codex's own `/quit` is how it exits; Claude's is `/exit`.

## Agents

| Command       | What it is                                                                  |
| ------------- | --------------------------------------------------------------------------- |
| `claude-2025` | Claude Code, `CLAUDE_CONFIG_DIR=~/.claude-2025`                             |
| `claude-2026` | Claude Code, `~/.claude-2026`, own OAuth token                              |
| `claude-2027` | Claude Code, `~/.claude-2027`, own OAuth token                              |
| `codex`       | OpenAI Codex CLI; `codex exec "<task>"` is the non-interactive form. Has computer use: screenshots, reading the screen, clicking apps. Its clicks are Accessibility actions with a virtual cursor, not HID events, so Gizmate's event tap, hotkeys and edge hover never see them (tester1's diagnosis, 2026-09-16). To drive Gizmate's own input from a pane use `cliclick` (posts HID-level events) while input is idle; use computer use only for eyes and for other apps |

The three Claudes are three accounts with separate usage limits. The status
line at the bottom of a Claude pane shows `Hourly` / `Weekly` bars; when one is
near full, or the session answers with a limit error, start the next request
in another account. A third limit hides behind those bars: "You've reached
your Fable limit" is a per-model cap that fires with the hourly bar at 20%
(dev1, 2026-09-17 10:35). The pane's task lives in a file, so the move is
`/exit`, launch the next account with the same `--mcp-config`, and send the
same one-line pointer; check `git status` first so nothing in flight is lost. They are aliases, so they exist only in the pane's zsh,
not in this session's Bash tool; from here, spell it out:
`CLAUDE_CONFIG_DIR="$HOME/.claude-2025" claude ...`.

## Context hygiene

A Claude pane's status line shows its context: `ctx: [█████████░]`. A full
one stops working silently (dev1 sat idle at 90% with a task queued). Rules:

- Tasks live in files, so a session holds nothing worth keeping between
  tasks. Before handing a pane a new task that does not continue the
  previous one, send `/clear`, then the one-line pointer.
- Read the bar when you read the pane. Above about 70% with more work
  queued: let the current task land, then `/clear` before the next.
- After `/clear` the agent has no memory of earlier messages: repeat the
  role line ("You are dev1. Read CLAUDE.md 'Panes and roles'") and say
  whether anything is in progress in the worktree.

- A dispatch that says "the app is restarting, wait for it" makes an
  agent wait for a second message that never comes (tester1 idled 35
  minutes on 2026-09-17). Give it the check instead: "when `pgrep -x
  Gizmate` shows one instance and `.build/debug/gizmo mcp` answers
  `tools/list`, go on", or dispatch after the restart is confirmed.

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
S=""; for n in tester1 tester2; do                                                # first free pane of the role
  c=$(CMUX_QUIET=1 cmux tree --workspace "$CMUX_WORKSPACE_ID" | grep "\[terminal\] \"$n\"" | grep -o 'surface:[0-9]*' | head -1); [ -n "$c" ] || continue
  CMUX_QUIET=1 cmux read-screen --surface "$c" --lines 3 2>/dev/null | grep -v '^\s*$' | tail -1 | grep -q '% *$' && { S=$c; break; }
done
[ -n "$S" ] && MINE=0 || { S=$(CMUX_QUIET=1 cmux new-pane --direction right --focus false | awk '{print $2}'); MINE=1
  sleep 2; CMUX_QUIET=1 cmux send-key --surface "$S" enter                   # wake read-screen
  until CMUX_QUIET=1 cmux read-screen --surface "$S" --lines 3 2>/dev/null | grep -q '%'; do sleep 1; done; }
CMUX_QUIET=1 cmux send --surface "$S" "claude-2027 $MCP"; sleep 1; CMUX_QUIET=1 cmux send-key --surface "$S" enter
until CMUX_QUIET=1 cmux read-screen --surface "$S" --lines 12 2>/dev/null | grep -q '❯'; do sleep 1; done
CMUX_QUIET=1 cmux send --surface "$S" "<request>"; sleep 1; CMUX_QUIET=1 cmux send-key --surface "$S" enter
sleep 30; CMUX_QUIET=1 cmux read-screen --surface "$S" --scrollback --lines 200 | grep -v '^\s*$' | tail -40
CMUX_QUIET=1 cmux send --surface "$S" "/exit"; sleep 1; CMUX_QUIET=1 cmux send-key --surface "$S" enter
[ "$MINE" = 1 ] && { sleep 3; CMUX_QUIET=1 cmux close-surface --surface "$S"; }
```

1. `swift build`, then restart the app per CLAUDE.md ("Restart the app after
   changes"). `swift run Gizmate` alone does not rebuild the `gizmo` shim
   that `~/.local/bin/gizmo` links to, and testers ran a stale one for six
   hours; `swift build --product gizmo` is fast and fixes that without a
   restart. Restart the app **before** opening the agent pane: killing
   Gizmate kills the socket and an already-open agent loses the server.
2. Take the first free pane of the role, or open a pane if none is free, and
   launch the agent. Long briefs go in a file (`docs/qa/mcp-tester-brief.md`);
   the `send` line is one sentence pointing at it plus the pane name.
3. If a question is on screen (trust this folder, approve a tool), answer it
   with `send` / `send-key`. Claude's own `/mcp` screen needs `escape` before
   anything else is typed.
4. Send the request, wait, read the scrollback. Read what the agent actually
   called and what came back, not just the last line.
5. `/exit`. Close the pane only if you opened it. `cmux tree` should look
   like it did before.
6. Route what testers found to a free dev, go to 1. Watch panes with a
   Monitor that emits new `git log` subjects and any tester pane back at `%`
   (an agent that quit), not by polling from `main` by hand.

Never leave an agent running in a pane when the task ends, and never start a
second one for the same request while the first is still answering.
