# Contributing to Gizmate

Thanks for helping. Gizmate grows in two ways: new **tools** (gizmos, web pages
in `~/Gizmos`) and new **calls** (`gizmate.*`, the parts of macOS a tool can
reach). Most good contributions are one of the two.

## Ways to help

- **Share a gizmo you made.** Post it in [Show and tell](https://github.com/ChoiVadim/nugumi/discussions/categories/show-and-tell)
  with its folder or a gist. The good ones can ship with the app.
- **Ask for a tool** with the *Gizmo idea* issue form.
- **Report a bug** with the *Bug report* form. A gizmo's `.gizmate/log.txt`
  usually says what went wrong.
- **Send a pull request** for a fix, a new call or a new shipped gizmo.

## Set up

You need macOS 14 or later and Xcode 26.

```sh
git clone https://github.com/ChoiVadim/nugumi.git gizmate && cd gizmate
swift build
swift run Gizmate     # a debug build; Sparkle updates are off
swift test
```

Quit any other copy of Gizmate first, since both would claim the same shortcuts.

## Where things are

- `Sources/Gizmate/WebGizmos/`: the gizmos that ship, seeded into `~/Gizmos` once.
- `Sources/Gizmate/Web/`: the runtime: `WebGizmoBridge` and `WebGizmoAssets`
  (the `gizmate.*` API, the kit CSS, the README the agent reads), and
  `Components/` (windows, apps, audio, displays, media, sensors and more).
- `Sources/Gizmate/Resources/RULES.md`: the owner's rules for how gizmos look,
  behave and are worded. It ships to every agent, so read it before UI work.
- `DESIGN.md`: the design system. Gizmos look like macOS (Control Center and a
  menu bar extra's menu are the reference) and are built from the kit's classes.

## Adding a gizmo

A gizmo is a folder with a `gizmo.json` and an `index.html`. Build it in
`~/Gizmos/<id>/` first: Gizmate reloads it on every save and writes
`.gizmate/log.txt` and `.gizmate/preview.png`, so you can see what it did.
When it is good, move it to `Sources/Gizmate/WebGizmos/<id>/` in a pull request.

- Use the kit's classes, not your own look, and keep the copy short and plain.
- No em dashes in anything a person reads.
- Match keys by `e.code`, never by the character: people type in other layouts.
- Keep a gizmo out of `Sources/Gizmate/WebGizmos/` until it is ready to ship.
  A build seeds that folder into `~/Gizmos`.

## Adding a call

When a gizmo needs something the API cannot do, add a `gizmate.*` call in
`Sources/Gizmate/Web/` rather than a special case in one gizmo, document it in
the README that `WebGizmoAssets` writes, and add a test under `Tests/`.
`Scripts/web-gizmo-eval.py` checks that a stranger's agent can use the API from
that README alone.

## Pull requests

- One change per pull request, with a subject that names it, in the style of the
  log: `feat(web): …`, `fix(llm): …`, `docs: …`.
- `swift build` and `swift test` pass. CI runs both on every pull request.
- For anything visible, add a screenshot.

By contributing, you agree that your work is released under the [MIT License](LICENSE).
