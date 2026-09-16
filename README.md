<div align="center">

<img src="docs/screenshots/logo.png" width="160" height="160" alt="Gizmate logo">

# Gizmate

**Your agent builds it. Gizmate keeps it.**

<br>

<a href="https://github.com/ChoiVadim/nugumi/releases">
  <img src="https://img.shields.io/badge/Download-Gizmate.dmg-7C3AED?style=for-the-badge&logo=apple&logoColor=white" alt="Download Gizmate" height="44">
</a>

<br><br>

<img src="https://img.shields.io/badge/macOS-14%2B-555?style=flat-square" alt="macOS 14+">
<img src="https://img.shields.io/github/v/release/ChoiVadim/nugumi?include_prereleases&filter=gizmate-*&style=flat-square&color=7C3AED" alt="Latest Gizmate release">
<img src="https://img.shields.io/github/downloads/ChoiVadim/nugumi/total?style=flat-square&color=4ade80" alt="Total downloads">

</div>

<br>

Gizmate is where the things your agent makes for you live. You already talk
to an agent: Claude Code, Codex, or anything that speaks MCP. Ask it for a
tool, and Gizmate is the runtime that makes it real on your Mac: a ring under
your cursor, your screen edges, native macOS actions, a Python worker, and the
MCP server the agent builds through. No editor to learn, no runtime to pick,
no project to set up. The conversation you already have is the whole interface.

Give your agent the one line Home shows:

```
Run ~/.local/bin/gizmo setup
```

`gizmo setup` prints the registration for the agent you run, with the path of
the installed app filled in:

```
Claude Code:    claude mcp add --scope user gizmate -- "/Applications/Gizmate.app/Contents/MacOS/gizmo" mcp
Codex:          codex mcp add gizmate -- "/Applications/Gizmate.app/Contents/MacOS/gizmo" mcp
Other clients:  {"mcpServers":{"gizmate":{"command":"/Applications/Gizmate.app/Contents/MacOS/gizmo","args":["mcp"]}}}
```

Reload the agent (in Claude Code, `/mcp`) and ask for something.

## What you can ask for

Eight requests people made through their own agents, worded as they typed
them. Each one builds today:

- "Count the words and characters in what I selected."
- "Turn the selection into Korean and put it on my clipboard."
- "Open the folder that contains the file I selected in Finder."
- "Turn a screenshot of a table into CSV on my clipboard."
- "Keep a running list of everything I copy today, on the right edge."
- "A tally counter on the left edge that I can click."
- "Show my next three calendar events on the left edge."
- "A pomodoro timer on the top edge: 25 minutes, then a note that it ended."

Under the hood a gizmo is one of three things: a prompt over text, a native
macOS action from a closed catalog, or a Python script. The agent picks. You
never have to.

## Where it lives

**The ring.** Middle-click anywhere and a ring of eight slots opens under the
cursor, with folders behind it for more. A gizmo on the ring acts on what is
in front of you: the selected text, the file selected in Finder, a screen area
you draw, or a question you type. Its result opens in a panel beside the
cursor, goes to the clipboard, replaces the selection, is read aloud, or
becomes a note, whichever the gizmo declares. Explain, Rewrite, Reply, Ask,
Capture and Dictate ship on the ring already.

**The edges.** The left, right and top edges of your screen each hold a strip
of tabs. A gizmo that resides rather than runs sits there showing what it has,
and you look at it or drag things out of it: a list of what you copied today,
a tally, your next three events, a pomodoro. Hover an edge to peek, pin it to
keep it open. Ask, the notes list and a folder shelf ship as residents.

**Shortcuts.** Any gizmo can take a global key. The shipped ones have defaults
(double-tap Control for Ask, Control-Option-S for Capture), your agent sets
one for anything it builds, and Settings › Shortcuts shows them all. A key on
a ring gizmo runs it; a key on a resident opens its edge.

## What else the agent can do

Everything you can do in the Gizmate window, the agent can do over MCP:

- **Settings.** Every value on every Settings page is readable and writable:
  the model in each of the fast, standard and deep slots, provider keys, the
  writing style per app, languages, About you, dictionary terms and snippets.
  "Use that model" and "add this about me" are one call each. Keys are
  write-only: the agent can set one, and can only ever see that one is set.
- **Placement.** The ring, its folders, the edges and the global shortcuts are
  one revisioned workspace. The agent puts a gizmo on a slot or an edge, moves
  it, gives it a key, and can open or close an edge panel to check its work.
- **State and results.** What a resident has collected from your screen and
  clipboard, and the artifacts a run produced, are readable, so the agent can
  verify what it built and fix it. A shipped gizmo the agent replaces stays
  restorable.

## What it is not

- **No hosting, no publishing.** Everything runs on this Mac, for the person
  who asked. There is no account, no gallery and no shared runtime.
- **No chat of its own.** Gizmate never talks to you and never decides what
  your agent meant. Home is one line to paste; everything else is a tool call
  from the agent you already run.
- **No sandbox.** A gizmo runs as you, with your user's file and network
  access, the same as anything your agent runs in its own shell. Your
  harness's permission prompt is the consent: a call that arrives over MCP was
  approved there, so Gizmate does not ask a second time.

## Install

Gizmate is in beta. Builds are GitHub pre-releases tagged `gizmate-vX.Y.Z`.
If you already run Nugumi, Gizmate installs **beside** it rather than replacing
it: the two are separate apps to macOS, so Nugumi keeps working and keeps its
own updates. Quit one before using the other, or both will answer the same
shortcuts. Your API keys and gizmos are copied over on first launch.

1. Download `Gizmate-X.Y.Z.dmg` from the [releases page](https://github.com/ChoiVadim/nugumi/releases).
2. Open the DMG and drag **Gizmate.app** to **Applications**.
3. Launch it, grant the two permissions onboarding asks for, and paste the
   line from Home into your agent.

Updates arrive through Sparkle: Gizmate checks once a day, and **Check for
Updates** in the menu bar checks now.

### Requirements

- macOS 14 Sonoma or later.
- Apple silicon. The beta DMG is arm64 only.
- A model, for gizmos that use one: local Ollama, or a key or sign-in for
  OpenAI, Anthropic, Google, OpenRouter, Codex or Claude Code. Set it in
  Settings › Models, or have your agent set it.
- The first Python gizmo downloads a small runtime (uv) once. Gizmate asks
  before it does.

### Permissions

- **Accessibility**, at onboarding: to read what you selected and to put a
  result back in its place.
- **Screen Recording**, at onboarding: for gizmos that take a screenshot.
- **Calendar**, **Automation** and **Microphone**, asked the first time a
  gizmo needs them: to read your next events, to ask Finder which files you
  selected, and to hear you dictate.

## License

Gizmate is available under the [PolyForm Noncommercial License 1.0.0](LICENSE). You can use, copy, and modify it for non-commercial purposes. Commercial resale or commercial use requires separate permission.

<br>

<div align="center">

Made in Seoul.

</div>
