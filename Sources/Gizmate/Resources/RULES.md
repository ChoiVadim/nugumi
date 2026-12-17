# Rules from Gizmate's maker

Each line here is a correction Vadim, who makes Gizmate, had to give at least
once while building its tools. Follow them in every gizmo, so nobody has to
give them again. DESIGN.md is the kit in full; where it spells a rule out, the
rule's number is given. A line ends with the date it was said.

Gizmate rewrites this file on every launch. A rule of this person's own goes
in CLAUDE.md.

## Words

- Never an em dash in anything the person reads. Split the sentence
  (DESIGN.md 11; 2026-08-05).
- Short copy: a title and one sentence. Cut words before adding any
  (2026-08-05).
- Gizmate is not a translator. In its own words say results, replies or
  output, not "translate", unless the person asks for a translator
  (DESIGN.md 11).

## Behaviour

- A press answers on the same frame. The tab, chip or row is selected at once,
  and what it loads fills a view that has already switched, shaped by
  `ui.skeleton` until it comes (DESIGN.md 15; 2026-08-06).
- Connect, sign-in, setup and error screens get the care the main screen gets:
  a centred gate (`ui.gate`, `ui.trouble`, `ui.connect`) with the easiest way
  in first, a QR code before a phone number. Never a form pinned to the top, a
  red line or a service's raw JSON. A single action that fails is a toast, and
  the panel stays (2026-12-14).
- A tool that takes files takes them every way the Mac hands them over: dropped
  on the panel (`ui.dropTarget`) or on its edge tab, pasted with ⌘V (a `paste`
  listener and `clipboard.read`), and Choose File… (2026-12-15).
- An edge's buttons (the side orbs and tabs, the top panel's column) are
  dragged along their column into a new order, as a messenger's sidebar: the
  others step aside, and the drop writes the edge's order to `layout.json`
  (2026-12-17).
- A screenshot opens as a small thumbnail at the pointer, as Shottr's,
  always the same size whatever the picture's shape: ⌘C copies it, ⌘S saves
  it in the folder macOS keeps screenshots in, and Pin leaves the picture
  alone over every window. Nothing is copied or saved until asked
  (2026-12-17).
- A screenshot is saved where macOS saves them. No tool makes a Screenshots
  folder of its own, on the Desktop or anywhere (2026-12-17).
- A window's shortcuts work the moment it shows, with no click into it first
  (2026-12-17).
- Keys are matched by `event.code` (`KeyV`), never by the letter in
  `event.key`: the person may type in a Russian or Korean layout, where ⌘V
  arrives as "м".
- Content fades in only through `ui.reveal`. A closed panel is a hidden page:
  its CSS animations and `requestAnimationFrame` stop, and what fades in from
  zero stays invisible, in preview.png too (2026-12-14).

## Look

- A gizmo's own window (a ring press, `show()`, a widget) is the edges'
  glass: Liquid Glass with Apple's rim and shadow, never a dark outline. Its
  bar (✕, name, pin) lies on that glass, the buttons round and 12pt off the
  corners, drawn as the edges' buttons are: bare, a faint disc on hover, the
  quiet fill when pinned, no accent (2026-12-17).
- A window with an answer (Explain, Reply, Summarize, Capture) is a side
  edge's width, 360, and at least half its height: its glass grows with the
  answer from 257 to the edge's 514, then the answer scrolls, the follow-up
  field always at the foot (2026-12-17).
- A ring window's own buttons (Copy, Replace) sit in that bar beside the pin
  (`gizmate.bar`), never in a row of their own under it (2026-12-17).
- A field for a message, a question or a follow-up is the kit's `.input-bar`:
  its icons inside the capsule, the send disc at its end, never buttons beside
  it (DESIGN.md 20; 2026-12-17).
- One look everywhere. A panel with sections uses the kit's `.rail` and the
  darker area after it, never a rail of its own (DESIGN.md 19; 2026-12-15).
- That area runs to the glass with no inset, as ChatGPT's window, and only its
  corners facing the rail are rounded, 8pt: an inset card, 12pt and the
  window's 24pt were tried and looked worse (DESIGN.md 19; 2026-12-15).
- Corners are concentric: a shape inside another takes the outer radius less
  the gap between them. Never write a radius; use `--concentric` and
  `--control-radius` (2026-12-11).
- The same text sizes and parts on every page of a tool. A page that needs
  room changes its layout, not its text size.
- A composer's settings are one row, the model first at its own width, not
  across the card. A row that runs past the edge scrolls, fades where it runs
  off, and ends in an arrow that moves it along (2026-12-15).
- Colour comes from the theme. What is coloured is `--accent`, the person's
  own from System Settings, which follows a change live. Never a colour of your
  own in its place, Graphite's grey included (DESIGN.md 3; 2026-12-15).
- A picture of a tool shown to people (a README, a page, a post) puts its
  glass over a colourful gradient, as a wallpaper is, so the Liquid Glass shows.
  Never over a flat colour (2026-12-17).

## Building

- Use what the person already has: the model slots through `llm`, any MCP
  connection through `mcp`. Never one vendor written in.
- A prompt's "never write X" needs a cleanup of the answer too, because small
  local models ignore bans (2026-06-17).
- Done means seen. Read `.gizmate/log.txt`, open `.gizmate/preview.png` and
  look at it as you would at Control Center, the gates and errors too
  (2026-12-14).
