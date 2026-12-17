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

Gizmate is where the tools your agent makes for you live on your Mac: a ring
that opens under your pointer over selected text, tabs on your screen edges, and
things that run in the background. Every tool is a small web page in
`~/Gizmos`, and the hard parts of macOS are ready-made calls it can use: what
you selected, the screen, drawing on it, your models, dictation, notes, files,
the clipboard, windows, audio and more.

Home is a chat with your own agent, Claude Code or Codex, already in that
folder and already knowing how every tool there works. Ask it for something:

- "A ring button that counts the words in what I selected."
- "Make Explain answer in Korean and shorter."
- "Keep everything I copy today on the right edge."
- "Use Claude Sonnet for the standard model and give Explain ⌃E."

It writes the tool, Gizmate reloads it on every save and shows the agent what
happened, and the tool is on your ring or your edge. The tools Gizmate ships
(Explain, Reply, Rewrite, Ask, Capture, Note, Clipboard, Dictate, Live and
more) are in the same folder in the same form: yours to change.

## Where it lives

- **The ring**: hold the shortcut or select text, and the buttons fan out
  under your pointer. Folders open more of them.
- **The edges**: move the pointer to the left, right or top edge to see its
  tabs.
- **Settings**: Ring and Edges are drawn as the ring and the screen; drag to
  arrange. Your agent can arrange them too (`~/Gizmos/layout.json`) and change
  any setting (`~/Gizmos/settings.json`).

## Models

Sign in with a plan you already pay for: Codex, Claude through your own
`claude` command, or Gemini through `agy` (Antigravity). Or add an API key
(OpenAI, Anthropic, Google, OpenRouter), or run models locally with Ollama.
Each tool picks a fast, standard or deep model; set them in Settings › Models.

## Install

Builds are GitHub pre-releases tagged `gizmate-vX.Y.Z`.

1. Download `Gizmate-X.Y.Z.dmg` from the [releases page](https://github.com/ChoiVadim/nugumi/releases).
2. Open the DMG and drag **Gizmate.app** to **Applications**.
3. Launch it and grant the permissions onboarding asks for.

Updates arrive through Sparkle: Gizmate checks once a day, and **Check for
Updates** in the menu bar checks now.

### Requirements

- macOS 14 Sonoma or later.
- For Home: Claude Code or Codex installed (Gizmate can install them).

### Permissions

- **Accessibility**: to read what you selected and put a result back in its place.
- **Screen Recording**: for tools that look at the screen.
- **Microphone**, **Calendar** and others are asked the first time a tool needs them.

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
