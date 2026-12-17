<div align="center">

<img src="docs/screenshots/logo.png" width="128" height="128" alt="Gizmate logo">

# Gizmate

**Your agent builds it. Gizmate keeps it.**

The tools your Claude Code or Codex writes for you, living on your Mac:<br>
a ring under your pointer, tabs on the screen edges, and things that run in the background.

<a href="https://gizmate.vercel.app"><img src="https://img.shields.io/badge/Download_for_Mac-0071E3?style=for-the-badge&logo=apple&logoColor=white" alt="Download for Mac" height="40"></a>
&nbsp;
<a href="https://gizmate.vercel.app"><img src="https://img.shields.io/badge/Website-2C2C2E?style=for-the-badge" alt="Website" height="40"></a>

<a href="https://github.com/ChoiVadim/nugumi/releases"><img src="https://img.shields.io/github/v/release/ChoiVadim/nugumi?include_prereleases&filter=gizmate-*&sort=semver&style=flat-square&label=release&color=0071E3" alt="Latest release"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-34C759?style=flat-square" alt="MIT License"></a>
<img src="https://img.shields.io/badge/macOS-14%2B-555?style=flat-square" alt="macOS 14+">
<a href="https://github.com/ChoiVadim/nugumi/actions/workflows/macos-ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/ChoiVadim/nugumi/macos-ci.yml?branch=main&style=flat-square&label=CI" alt="CI"></a>
<a href="https://github.com/ChoiVadim/nugumi/stargazers"><img src="https://img.shields.io/github/stars/ChoiVadim/nugumi?style=flat-square&color=FFCC00" alt="GitHub stars"></a>

</div>

<br>

<p align="center"><img src="docs/screenshots/tools.png" width="900" alt="Six of Gizmate's tools on Liquid Glass: Folder hub, Now Playing, Explain, Clipboard, Sound and System Monitor, shown with sample files"></p>

## Why

Agents can write a useful tool in a few minutes now. Then it sits in a terminal,
because a tool on a Mac needs a place to live and a way into the Mac: what you
selected, the screen, the microphone, your files, a model to think with.

Gizmate is that place. Every tool is a small web page in `~/Gizmos`, and the
hard parts of macOS are ready-made calls it can use. 53 tools ship in the box,
written the same way, so your agent learns from them and you can change any of them.

## How it works

Home is a chat with your own agent, Claude Code or Codex, already in `~/Gizmos`
and already knowing how every tool there works. Ask it for something:

- "A ring button that counts the words in what I selected."
- "Make Explain answer in Korean and shorter."
- "Keep everything I copy today on the right edge."
- "Use Claude Sonnet for the standard model and give Explain ⌃E."

It writes the tool, Gizmate reloads it on every save and leaves the agent a log
and a picture of what happened, and the tool is on your ring or your edge.

This is the whole of the first request above, as the agent writes it:

```html
<!-- ~/Gizmos/word-count/gizmo.json -->
{ "name": "Word Count", "description": "Counts the words you selected.",
  "icon": "textformat.123", "place": "ring", "window": false }

<!-- ~/Gizmos/word-count/index.html -->
<script>
(async () => {
  const text = await gizmate.selection();
  const words = text.split(/\s+/).filter(Boolean).length;
  await gizmate.toast(`${words} words`);
  gizmate.close();
})();
</script>
```

`window.gizmate` reaches the selection and the clipboard, the screen (capture,
drawing, text recognition), your models, dictation and notes, files and Finder,
windows, apps, audio, displays, media, sensors and processes, other services'
MCP servers, and a headless agent of its own. The agent reads the full reference
in `~/Gizmos/README.md`, which Gizmate writes on every launch.

## Where tools live

- **The ring**: hold the shortcut or select text, and the buttons fan out
  under your pointer. Folders open more of them.
- **The edges**: move the pointer to the left, right or top edge to see its
  tabs.
- **The background**: tools with no window, like Clean URL or DMG Installer.
- **Settings**: Ring and Edges are drawn as the ring and the screen; drag to
  arrange. Your agent can arrange them too (`~/Gizmos/layout.json`) and change
  any setting (`~/Gizmos/settings.json`).

## What's in the box

53 tools ship with Gizmate. These are the ones its maker keeps in the ring and
on the screen edges every day; [browse all of them](Sources/Gizmate/WebGizmos),
each a folder you can read.

**The ring**

| Tool | What it does |
| --- | --- |
| [Explain](Sources/Gizmate/WebGizmos/explain) | Select text and get it explained in plain words, in your language. |
| [Rewrite](Sources/Gizmate/WebGizmos/rewrite) | Rewrites your draft in your own style for the app you are in, and puts it in place. |
| [Reply](Sources/Gizmate/WebGizmos/reply) | Drafts a reply to the selected message, or answers the selected question. |
| [Ask](Sources/Gizmate/WebGizmos/ask) | Ask anything about what is on your screen. It sees a screenshot and can point at the answer right on the screen. |
| [Screenshot](Sources/Gizmate/WebGizmos/screenshot) | Takes a screenshot of an area or the whole screen and shows it small at the pointer: ⌘C copies it, ⌘S saves it where macOS keeps screenshots, or pin it to the screen. |
| [Window Layout](Sources/Gizmate/WebGizmos/window-layout) | Snaps the window in front to a half, a third or the full screen, and puts it back. |
| [Color Picker](Sources/Gizmate/WebGizmos/color-picker) | Pick a color anywhere on the screen and copy it as HEX, RGB or HSL. |
| [Note](Sources/Gizmate/WebGizmos/note) | Saves the selected text as a note in one press, sorted by tag. Read and write your notes on the edge. |
| [Scan QR](Sources/Gizmate/WebGizmos/qr-from-screen) | Drag over a QR code on the screen. A link opens in the browser, anything else is copied. |
| [Dictate](Sources/Gizmate/WebGizmos/dictate) | Speak and your words are typed wherever the cursor is. Press again to stop. |
| [Live](Sources/Gizmate/WebGizmos/live) | Live subtitles in your language for what you hear, from the microphone or the Mac's own sound. |

**Left edge**

| Tool | What it does |
| --- | --- |
| [Clipboard](Sources/Gizmate/WebGizmos/clipboard) | Everything you copied: text, pictures and files. Click one to paste it again, drag it out, or pin it. |
| [Screenshots](Sources/Gizmate/WebGizmos/screenshots) | All your screenshots on the screen edge. Edit them, drag them out, or name them by what they show. |
| [Folder hub](Sources/Gizmate/WebGizmos/folder-hub) | Your favorite folders on the top edge, newest files first. Drag files in and out of them. |
| [Cloud](Sources/Gizmate/WebGizmos/drive-drop) | Your Google Drive on the screen edge: browse it, drag files out to any app, or drop files in to upload them. |
| [Saved Messages](Sources/Gizmate/WebGizmos/telegram-saved) | Your Telegram Saved Messages on the screen edge. Drag files out, or drop files in to save them. |

**Top edge**

| Tool | What it does |
| --- | --- |
| [Sound](Sources/Gizmate/WebGizmos/sound) | Output and input devices, the volume, and a separate volume for every app that plays sound. |
| [Now Playing](Sources/Gizmate/WebGizmos/now-playing) | What is playing on your Mac, with its cover and play, pause and skip buttons. |
| [Task Manager](Sources/Gizmate/WebGizmos/task-manager) | Every app and process with the CPU, memory, energy, disk and network it uses, live. Quit an app or stop a process from its row. |
| [System Monitor](Sources/Gizmate/WebGizmos/system-monitor) | Temperatures, fans, battery, memory and disk at a glance, with alerts when the Mac runs hot or low. |
| [Displays](Sources/Gizmate/WebGizmos/displays) | Brightness for every screen, and the speaker volume of an external monitor. |
| [Network](Sources/Gizmate/WebGizmos/network) | Your public and local IP address, live download and upload speed, and a speed test. |
| [Shelf](Sources/Gizmate/WebGizmos/shelf) | A spot on the screen edge to drop files and text, then drag them out to any app later. |
| [Scratchpad](Sources/Gizmate/WebGizmos/scratchpad) | Tabs of notes on the screen edge that save as you type, with simple Markdown formatting. |
| [Homebrew](Sources/Gizmate/WebGizmos/homebrew) | What Homebrew has installed and what is outdated. Search, install, upgrade or remove packages. |

**Right edge**

| Tool | What it does |
| --- | --- |
| [Inbox](Sources/Gizmate/WebGizmos/inbox) | Telegram, Messages, Slack, Gmail and more in one list. Read and reply without opening each app. |
| [Note](Sources/Gizmate/WebGizmos/note) | Saves the selected text as a note in one press, sorted by tag. Read and write your notes on the edge. |
| [Ask](Sources/Gizmate/WebGizmos/ask) | Ask anything about what is on your screen. It sees a screenshot and can point at the answer right on the screen. |
| [Generate](Sources/Gizmate/WebGizmos/generate) | Make pictures, video clips, music and speech from a description, or turn a recording into text. |

## Models

Sign in with a plan you already pay for: Codex, Claude through your own
`claude` command, or Gemini through `agy` (Antigravity). Or add an API key
(OpenAI, Anthropic, Google, OpenRouter), or run models locally with Ollama.
Each tool picks a fast, standard or deep model; set them in Settings › Models.

## Install

1. Download Gizmate from [gizmate.vercel.app](https://gizmate.vercel.app), or `Gizmate-X.Y.Z.dmg` from the newest `gizmate-v` [release](https://github.com/ChoiVadim/nugumi/releases).
2. Open the DMG and drag **Gizmate.app** to **Applications**.
3. Launch it and grant the permissions onboarding asks for.

The app is signed with a Developer ID and notarized by Apple, for Apple Silicon and Intel. Updates
arrive through Sparkle: Gizmate checks once a day, and **Check for Updates** in
the menu bar checks now.

**Requirements**: macOS 14 Sonoma or later. For Home, Claude Code or Codex
(Gizmate can install them).

**Permissions**: Accessibility, to read what you selected and put a result back
in its place. Screen Recording, for tools that look at the screen. Microphone,
Calendar and others are asked the first time a tool needs them.

## Build from source

You need Xcode 26.

```sh
git clone https://github.com/ChoiVadim/nugumi.git gizmate && cd gizmate
swift run Gizmate    # a debug build; updates are off
swift test
```

`Scripts/build-app-bundle.sh` makes the signed `.app` and DMG.

## Contributing

New tools, fixes and ideas are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md)
first, share what you built in [Show and tell](https://github.com/ChoiVadim/nugumi/discussions/categories/show-and-tell),
and ask in [Discussions](https://github.com/ChoiVadim/nugumi/discussions).

If Gizmate is useful to you, a ⭐ helps other people find it.

## License

Gizmate is open source under the [MIT License](LICENSE).

It builds on other open-source work, each under its own license: the Home chat
is ported from [Orca](https://github.com/stablyai/orca) and
[T3 Code](https://github.com/pingdotgg/t3code) (MIT), updates come from
[Sparkle](https://github.com/sparkle-project/Sparkle), the permission guide from
[PermissionGuide](https://github.com/fcjr/PermissionGuide), Telegram from
[TDLib](https://github.com/tdlib/td), icons from [Phosphor](https://phosphoricons.com)
(MIT) and the pixel font from Pixelify Sans (OFL).

<br>

<div align="center">

Made in Seoul.

</div>
