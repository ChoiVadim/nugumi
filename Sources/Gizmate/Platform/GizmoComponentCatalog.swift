import Foundation
import GizmateToolAgentCore

enum GizmoComponentCatalog {
    /// One thing a view can be. `config` is the whole of what a manifest may
    /// say about how it draws: which keys of an item make a row's two lines,
    /// what an empty list says, what a button is called. There is no styling
    /// key and never will be one; every component draws itself through the
    /// edge kit the shipped residents use (DESIGN.md §21), and staging
    /// refuses a key that is not listed here.
    struct Component: Codable, Sendable {
        let id: String
        let summary: String
        let bindings: [String]
        let events: [String]
        /// `config` keys by name, with what each one means.
        let config: [String: String]

        init(id: String, summary: String, bindings: [String], events: [String], config: [String: String] = [:]) {
            self.id = id
            self.summary = summary
            self.bindings = bindings
            self.events = events
            self.config = config
        }
    }

    private static let rowKeys = [
        "titleKey": "The item key whose value is the row's title.",
        "subtitleKey": "The item key whose value is the row's second line, in the secondary ink.",
        "emptyText": "What the view says while it holds no items.",
    ]

    static let components: [Component] = [
        .init(id: "stack", summary: "Vertical group of child views, with an optional title drawn as a section label.", bindings: ["title"], events: []),
        .init(id: "text", summary: "Plain text; selectable and reusable.", bindings: ["content"], events: []),
        .init(id: "markdown", summary: "Formatted text using Gizmate's existing markdown presentation.", bindings: ["content"], events: []),
        .init(id: "table", summary: "Typed columns and rows with stable row IDs. Columns share the resident's width equally and cells wrap, so three or four columns is what reads on an edge.", bindings: ["content"], events: ["select"]),
        .init(id: "list", summary: "Records or collection items as note cards, 14pt apart with nothing ruled between: a title, its second line at the trailing end where a note's tag sits, the item's child views under them, and its select actions at the bottom trailing corner, shown while the pointer is on the card when every one names an icon. The one click action is the card itself: a press anywhere on it runs that operation with the item. A drag binding ({source: item, path: [content]}) lets the card be dragged out of the panel, a text value as text, a file or image value as its file. Child views bind to item.", bindings: ["items", "query", "drag"], events: ["select", "click"], config: rowKeys),
        .init(id: "grid", summary: "Records or collection items as cells: children above, the name under them, select actions as buttons, the one click action a press on the cell. Child views bind to item.", bindings: ["items", "query"], events: ["select", "click"], config: rowKeys),
        .init(id: "gallery", summary: "Image/file collection with previews, drag and reusable item references.", bindings: ["items"], events: ["select"], config: ["emptyText": rowKeys["emptyText"]!]),
        .init(id: "card", summary: "A titled record in a card: child components and action buttons inside one frame.", bindings: ["title", "subtitle", "content"], events: ["click"]),
        .init(id: "file", summary: "Native file preview with Open and Reveal actions.", bindings: ["content"], events: []),
        .init(id: "image", summary: "Image preview from a typed image value; inside a list or grid row, a 56pt thumbnail that opens in Quick Look.", bindings: ["content"], events: []),
        .init(id: "annotations", summary: "Image with typed overlay marks; the data remains available to other tools.", bindings: ["content", "image"], events: []),
        .init(id: "chart", summary: "A series of numbers as a line: bind content to an array of \(KitChart.minimumCount) to \(KitChart.maximumCount) finite numbers, from state or from an output. The line is normalised to its own lowest and highest rather than to zero, so a reading that idles between 18 and 22 still shows its shape, and a series with no shape draws a flat line through the middle. Fewer than \(KitChart.minimumCount) points is not a line and draws nothing, so a series an operation fills over time starts as an empty array. Inside a list or grid row it draws under the row's lines, which is how a reading shows its recent shape beside its number.", bindings: ["content"], events: []),
        .init(id: "meter", summary: "How full something is, as a bar: bind content to a number from 0 through 1. The track is drawn at zero too, so an empty bar reads as a measurement that is zero rather than a row that failed to load. A percent divides by a hundred in the operation that produces it, where its author knows which of the two it has; a value outside 0 through 1 draws nothing, since a bar pinned at full would hide that the number meant something else.", bindings: ["content"], events: []),
        .init(id: "form", summary: "Named controls. Bind each control to input or state, or, in a form among a list's children, to the row itself ({source: item, path: [title]}), which writes that record in state by its id so a card is edited in place. Edits are held until the form's button: its submit action writes the edited state and passes the values to an operation, and a form of state-bound controls with no action gets a Save button.", bindings: ["title"], events: ["submit"], config: ["label": "The form's button, when it has one: its one submit action's, or the Save button of a form with none. Without it the button reads its action's id as words, or Save.", "autosave": "true: no button; what the controls hold is submitted a second after the person stops typing and at once when the form goes away (Back or the panel closing), running its one submit action, the way a note saves. For text edited in place, such as a page or a note: bind the controls to state and pass the edited state to the action's operation with {source: state, path: [...]}."]),
        .init(id: "button", summary: "The kit's button; label from title binding or config.label; invokes an operation.", bindings: ["title"], events: ["click"], config: ["label": "The button's label when no title is bound."]),
        .init(id: "timer", summary: "Time counted on the screen, in tenths, with no run per tick: up from startedAt, the state key holding the instant counting began as seconds since 1970 (python's time.time()), plus elapsed, the seconds counted before that instant; or down to until, the state key holding the instant a countdown ends, as seconds since 1970 or an ISO 8601 date (2026-09-17T08:00:00+09:00; with no offset, the Mac's time zone). While until holds an instant the readout counts down to it and shows 0:00.0 from then on, and lifecycle onTimerEnd runs its operation once at that instant, shown or not; otherwise while startedAt is a number the readout runs up, and null or absent, it shows elapsed. Start, stop and reset are the app's own buttons, whose operations write those keys (start: startedAt = now; stop: elapsed += now - startedAt, startedAt = null; reset: both to zero and null; a countdown: until = its end, null to clear it), so no onRefresh is needed to keep it moving.", bindings: ["title", "startedAt", "elapsed", "until"], events: []),
    ]

    /// The one paragraph an agent reads about how an app looks, in the
    /// initialize text and again in components_list. It is the whole of
    /// DESIGN.md §21 that a manifest can act on.
    static let kitRule = "The components are the whole vocabulary of an app's views, and there is no styling: no colour, size, padding or radius can be named, and staging refuses a config key a component does not list. Every component draws itself through the same kit as Gizmate's own edge residents (Notes, the folder hub, Ask), so an app looks like them by construction. Use stack to group, with a title drawn as a section label; text and markdown for prose; list for records as note cards (titleKey, subtitleKey, emptyText; a text or image child for the body); grid for records as cells; gallery for images and files with previews; card for one record in a frame; table for typed columns; file, image and annotations for one typed value; chart for a series of numbers as a line and meter for how full something is, each bound to content; form for controls the person edits (with config.autosave true it has no button and saves as the person types, the way a note does: for a page or a note edited in place; among a list's children, controls bound to the row ({source: item, path: [title]}) edit that card where it is, the list's items being state and each record carrying an id, and the submit action receives the row as written); button for one action; timer for time counted on the screen from an instant in state, up from startedAt or down to until, with no run per tick. A resident draws no name of its own (its tab has it) and has no refresh control: it is current on its own, running onMount (else onRefresh) each time its panel opens and onRefresh every refreshIntervalSeconds while shown, so never add a refresh button or a refresh action; what must stay current while hidden runs on onInterval. On an edge a resident is a tab showing only its icon; everything it has to show is in its panel. One view replaces another in the same panel through when and unless, never through a window or a link out: a list of chats declares unless {source: state, path: [thread]} and the chat declares when on the same key, the row's click action runs an operation that returns the state with thread filled (the messages, and whatever the chat's form sends to), so the list gives way to the chat, and a Back button whose operation returns thread null brings the list back; a view with neither is always drawn. An input of the operation a resident runs first (its onMount operation, else run, else the first) that no control, action input, lifecycle trigger or acquisition supplies is drawn as a field above its views; bind every such input with a control or an action's inputs, and no field is drawn. An input with an acquisition gets no field: the Mac acquires it when that operation runs, as from any surface."

    /// What a control's `config` may say, for every control kind.
    static let controlConfig = [
        "placeholder": "Placeholder text for a text, textarea or number control.",
        "typedJSON": "true to edit a non-text value as JSON.",
    ]

    /// One port of a native capability: its name and the data types it takes.
    struct NativePort: Codable, Sendable {
        let name: String
        let types: [GizmoDataTypeV2]
    }

    /// What a `.native` operation may declare. Every input is required and
    /// single-valued; outputs are optional and any subset may be declared.
    /// This is the contract `capabilities.list` hands an agent and the one
    /// `validate` holds a draft to, so the two cannot disagree (tester1 F2).
    struct NativeCapability: Codable, Sendable {
        let summary: String
        let inputs: [NativePort]
        let outputs: [NativePort]
        /// `execution.config` keys by name, with what each one means.
        let config: [String: String]
    }

    private static let deliveryText = NativePort(name: "text", types: [.text, .markdown])
    /// The clipboard takes a picture too: the one delivery a copied image
    /// can come back through (a clipboard history's "copy again").
    private static let clipboardContent = NativePort(name: "text", types: [.text, .markdown, .image])
    private static let revealedFile = NativePort(name: "file", types: [.file, .image, .audio, .video, .text])

    static let nativeCapabilities: [String: NativeCapability] = [
        "capture.extract": .init(
            summary: "Read text and bounding-box annotations from the image input with on-device OCR. Give the image input acquisition [\"screenshot\"] so a run from the Ring captures the screen when no image is supplied.",
            inputs: [.init(name: "image", types: [.image])],
            outputs: [.init(name: "image", types: [.image]), .init(name: "text", types: [.text]), .init(name: "annotations", types: [.annotations])],
            config: [:]),
        "image.markup": .init(
            summary: "Show the image input over the person's screen and let them draw on it with the red pen; Return gives the picture back with the drawing in it as the image output, Esc or no stroke cancels the run. A picture the person keeps (one from their own folder, with its originalPath) is also saved beside it as \"<name> marked\", never over it. For \"let me draw on this\" over a picture that already exists; over the live screen, an image input acquires drawnScreen or drawnScreenshot instead. A run over MCP shows nothing on the screen, so it fails saying so; a resident's card or the Ring runs it.",
            inputs: [.init(name: "image", types: [.image])],
            outputs: [.init(name: "image", types: [.image])],
            config: [:]),
        "delivery.clipboard": .init(
            summary: "Copy the text input to the clipboard: its text, or an image value, put on the clipboard as PNG and TIFF.",
            inputs: [clipboardContent], outputs: [clipboardContent], config: [:]),
        "delivery.notes": .init(
            summary: "Save the text input to the user's Notes in Gizmate, titled with the gizmo's name.",
            inputs: [deliveryText], outputs: [deliveryText], config: [:]),
        "delivery.notification": .init(
            summary: "Show the text input as a macOS notification titled with the gizmo's name, so a reminder or an alert reaches the person without a window. macOS asks once, from Gizmate, whether it may notify. Unavailable on a copy of Gizmate that runs outside an app bundle.",
            inputs: [deliveryText], outputs: [deliveryText], config: [:]),
        "delivery.speak": .init(
            summary: "Read the text input aloud, in its own language: a macOS voice picked for the language the text is in (its default region's voice, fr-FR before fr-CA, unless the person's languages name a region), or OpenAI's voice when the person turned that on in Settings › General. A short text the detector is unsure of is read in the person's own language; config.language fixes the language when the gizmo knows it, and config.rate sets the speed.",
            inputs: [deliveryText], outputs: [deliveryText], config: ["rate": GizmoSpeechRate.contract, "language": GizmoSpeechLanguage.contract]),
        "delivery.replace": .init(
            summary: "Replace the selection in the application the run started from with the text input, or paste an image value there, by pasting; over text that application does not let the person edit, nothing changes and the run still reports it delivered. A run from the Ring or a shortcut pastes into the application it started from; a run a resident's card or button starts pastes into the application in front, where the person is typing; a run over MCP or a lifecycle trigger has nowhere to paste and skips it.",
            inputs: [clipboardContent], outputs: [clipboardContent], config: [:]),
        "delivery.reveal": .init(
            summary: "Show the file input in Finder, selected in its folder: its originalPath, where the person keeps it, when it came into a run as an input, otherwise its path; a text input is the path of a file or folder on this Mac.",
            inputs: [revealedFile], outputs: [revealedFile], config: [:]),
        "delivery.annotate": .init(
            summary: "Draw the marks input over the screen the image input was captured from, where the person is looking, the overlay Ask draws: circles, boxes, arrows and short labels, in fractions from 0 to 1 of the image. The image input acquires screen, drawnScreen or drawnScreenshot; a picture from anywhere else has no place on the screen and draws nothing. Escape or the next drawing clears it. A run over MCP skips it. A prompt's annotations output may carry delivery annotate to draw in the same run.",
            inputs: [.init(name: "marks", types: [.annotations]), .init(name: "image", types: [.image])],
            outputs: [.init(name: "marks", types: [.annotations])], config: [:]),
        "calendar.events": .init(
            summary: "Read the person's calendar events from now over a window (config.hours or config.days, 24 hours by default), soonest first, at most config.limit: an events table (title, start, end, calendar, location) and one line each as text. macOS asks the person for Calendar access once, from Gizmate, at first use; a python gizmo cannot read Calendar.",
            inputs: [],
            outputs: [.init(name: "events", types: [.table]), .init(name: "text", types: [.text, .markdown])],
            config: ["hours": "The window from now, in hours (24 when neither hours nor days is set).",
                     "days": "The window from now, in days; hours wins when both are set.",
                     "limit": "At most this many events, soonest first."]),
        "calendar.createEvent": .init(
            summary: "Add one event to the person's calendar from the event input, a record \(CalendarEventDraft.shape): start and end as \(CalendarEventDraft.dateShapes); durationMinutes (60 by default) when end is absent. Outputs the event's id and a one-line confirmation. macOS asks the person for Calendar access once, from Gizmate, at first use; a python gizmo cannot write Calendar. A prompt's record output may carry delivery calendar to run this in the same run.",
            inputs: [.init(name: "event", types: [.record])],
            outputs: [.init(name: "eventID", types: [.text]), .init(name: "text", types: [.text, .markdown])],
            config: ["calendar": "The calendar to add to, by name; the record's own calendar wins, and the person's default calendar is used when neither names one."]),
        "contacts.search": .init(
            summary: "Look up whoever the name input matches in the person's Contacts, at most config.limit, by name, organization or nickname, since the address book does the matching and knows about all three: a contacts table (name, organization, phones, emails) and one block each as text. macOS asks the person for Contacts access once, from Gizmate, at first use; a python gizmo cannot read Contacts. Give the input acquisition [\"selection\"] or [\"ask\"] to look up what the person selected or typed.",
            inputs: [.init(name: "name", types: [.text])],
            outputs: [.init(name: "contacts", types: [.table]), .init(name: "text", types: [.text, .markdown])],
            config: ["limit": "At most this many people, by name."]),
        "reminders.list": .init(
            summary: "Read the person's open reminders: the ones due from now over a window (config.hours or config.days, 24 hours by default) and, unless config.undated is false, the ones with no date at all, which is most of what a to-do list holds. Dated first and soonest first, then undated, at most config.limit: a reminders table (title, due, list, notes) and one line each as text. macOS asks the person for Reminders access once, from Gizmate, at first use; a python gizmo cannot read Reminders.",
            inputs: [],
            outputs: [.init(name: "reminders", types: [.table]), .init(name: "text", types: [.text, .markdown])],
            config: ["hours": "The window from now, in hours (24 when neither hours nor days is set).",
                     "days": "The window from now, in days; hours wins when both are set.",
                     "undated": "false to leave out the reminders with no due date; they are included by default.",
                     "limit": "At most this many reminders, soonest first."]),
        "reminders.create": .init(
            summary: "Add one reminder from the reminder input, a record \(ReminderDraft.shape): title alone is required, and due, when there is one, is \(CalendarEventDraft.dateShapes) and gets an alarm at that instant, because a due date nobody is told about is not what \"remind me\" means. Outputs the reminder's id and a one-line confirmation. macOS asks the person for Reminders access once, from Gizmate, at first use; a python gizmo cannot write Reminders.",
            inputs: [.init(name: "reminder", types: [.record])],
            outputs: [.init(name: "reminderID", types: [.text]), .init(name: "text", types: [.text, .markdown])],
            config: ["list": "The reminder list to add to, by name; the record's own list wins, and the person's default list is used when neither names one."]),
        "window.place": .init(
            summary: "Move and size the front application's focused window to the region the region input names, on the screen the window is on, less its menu bar and Dock: \(WindowRegion.names). Give the input a defaultValue for a tool that always places the same way. Outputs one line saying what moved where. Done through the Accessibility grant Gizmate holds; unavailable while that is off. A python gizmo does not drive windows itself.",
            inputs: [.init(name: "region", types: [.text])],
            outputs: [.init(name: "text", types: [.text, .markdown])],
            config: [:]),
        "system.appearance": .init(
            summary: "Switch the Mac's appearance as the mode input says: \(AppearanceMode.names) (toggle flips whatever is on). Give the input a defaultValue for a tool that always does the same. Outputs one line saying which mode is on, and dark, a boolean. Done through System Events, so macOS asks the person once whether Gizmate may control it; a python gizmo does not change the appearance itself.",
            inputs: [.init(name: "mode", types: [.text])],
            outputs: [.init(name: "text", types: [.text, .markdown]), .init(name: "dark", types: [.boolean])],
            config: [:]),
        "app.activate": .init(
            summary: "Bring the application the app input names to the front, launching it if it is not running. The name is what the Mac shows (Safari, Google Chrome) or a bundle id (com.apple.Safari); a running application is matched by either, and one that is not running by its bundle id or by its name in Applications. Give the input a defaultValue for a tool that always goes to the same place. Outputs one line saying what came to the front, and app, its name. Nothing is asked: this is not an Apple event. Refused while the screen is locked, and a python gizmo does not activate applications itself.",
            inputs: [.init(name: "app", types: [.text])],
            outputs: [.init(name: "text", types: [.text, .markdown]), .init(name: "app", types: [.text])],
            config: [:]),
        "music.control": .init(
            summary: "Do what the action input says in Music or Spotify: \(MusicAction.names). The optional app input names the player (\(MusicApp.names)); without it, whichever is running, and whichever is playing when both are. A player that is not running is never asked anything and never started, because starting one to pause it would begin playing something nobody asked for, so the run fails instead saying so. Outputs one line saying what is playing now, playing as a boolean, and track and artist. Done through each player's own scripting dictionary, so macOS asks the person once whether Gizmate may control it; a python gizmo does not run osascript itself.",
            inputs: [.init(name: "action", types: [.text])],
            outputs: [.init(name: "text", types: [.text, .markdown]), .init(name: "playing", types: [.boolean]),
                      .init(name: "track", types: [.text]), .init(name: "artist", types: [.text])],
            config: [:]),
        "system.open": .init(
            summary: "Open the target input in its default application, or in the one config.app names. A text target is a URL (the first scheme://… in the text, so a link among other words opens; mailto:, tel: and x-apple.… too), a bare domain (example.com, given https://), or the path of a file or folder on this Mac; a file target (a file, image, audio or video value) opens at its originalPath, where the person keeps it. Outputs one line saying what opened and in which application (Opened https://example.com/ in Safari.). Give the input acquisition [\"clipboard\"] or [\"selection\"] to open what the person copied or selected. Nothing is asked and nothing installed; a python gizmo does not run open or webbrowser itself.",
            inputs: [.init(name: "target", types: [.text, .file, .image, .audio, .video])],
            outputs: [.init(name: "text", types: [.text, .markdown])],
            config: ["app": "The application to open it in, by name as Finder shows it (Safari, Google Chrome), by bundle id (com.apple.Safari) or by the path of its .app; the default application when absent."]),
    ]

    /// The compatibility executor behind the shipped ring actions and tools
    /// saved before V2. Not in the catalog an agent sees: nothing new is
    /// built on it, and its ports are whatever the old definition had.
    static let legacyCapability = "legacy.execute"

    static let acquisitions = ["selection", "clipboard", "ask", "dictation", "finderSelection", "files", "screenshot", "screenshotText", "screen", "drawnScreen", "drawnScreenshot", "frontWindow", "locale", "power"]

    /// The capability strings a run is asked to allow, and where each comes
    /// from. None is declared by hand except the native capability an
    /// operation uses (tester1 F4).
    static let permissions: [String: String] = [
        "execution.trusted-local": "Run a python entry with the user's own file and network access. Implied by runtime python; asked once per package.",
        "input.selection": "Read the text selected in the front application. Implied by acquisition selection.",
        "input.clipboard": "Read the clipboard's text and its change count. Implied by acquisition clipboard.",
        "input.ask": "Ask the user for text in a panel. Implied by acquisition ask; the panel is the consent.",
        "input.dictation": "Use the microphone. Implied by acquisition dictation.",
        "input.finderSelection": "Read which files are selected in Finder; macOS asks once for Automation access to Finder. Implied by acquisition finderSelection.",
        "input.files": "Let the user pick files. Implied by acquisition files; the picker is the consent.",
        "input.screenshot": "Capture a screen area as an image. Implied by acquisition screenshot.",
        "input.screenshotText": "Capture a screen area and read its text. Implied by acquisition screenshotText.",
        "input.drawnScreen": "Let the user draw over the screen and capture it. Implied by acquisition drawnScreen.",
        "input.screen": "Capture the whole display under the pointer as an image, at its native pixels. Asks nothing, so a lifecycle run may take it; a run over MCP does not. Implied by acquisition screen.",
        "input.drawnScreenshot": "Let the user drag a screen area, draw over it and capture it. Implied by acquisition drawnScreenshot.",
        "input.frontWindow": "Read the front application's name, its window title and, in a browser, the page address and the page's readable text, through Accessibility; in Finder, also the front window's folder and the selected items, for which macOS asks once for Automation access to Finder. Implied by acquisition frontWindow.",
        "input.locale": "Read the Mac's Language & Region settings: locale, language and preferred languages, region, time zone, measurement system, temperature unit, hour cycle, currency, first weekday and decimal separator. Asks nothing and holds no location, so a run over MCP acquires it too, as it does power. Implied by acquisition locale.",
        "input.power": "Read the Mac's battery through IOKit: the charge percent, whether it is charging, plugged in or full, the minutes remaining when macOS knows them, low power mode and the battery's health. Asks nothing and holds nothing of the screen, so a run over MCP acquires it too, and a lifecycle run may read it. Implied by acquisition power.",
        "calendar.events": "Read the events on the person's calendars for a window ahead; macOS asks once for Calendar access, from Gizmate, at first use. Named by a native operation's execution.capability.",
        "calendar.createEvent": "Add an event to the person's calendar; macOS asks once for Calendar access, from Gizmate, at first use. Named by a native operation's execution.capability, or implied by a record output's delivery calendar.",
        "window.place": "Move and size the front application's window through Accessibility. Named by a native operation's execution.capability.",
        "system.appearance": "Switch the Mac between light and dark appearance through System Events; macOS asks once, from Gizmate, whether it may control System Events. Named by a native operation's execution.capability.",
        "system.open": "Open a URL or a file in its default application or in a named one. Named by a native operation's execution.capability.",
        "contacts.search": "Look somebody up in the person's Contacts; macOS asks once for Contacts access, from Gizmate, at first use. Named by a native operation's execution.capability.",
        "reminders.list": "Read the person's reminders; macOS asks once for Reminders access, from Gizmate, at first use. Named by a native operation's execution.capability.",
        "reminders.create": "Add a reminder for the person; macOS asks once for Reminders access, from Gizmate, at first use. Named by a native operation's execution.capability.",
        "app.activate": "Bring one application to the front, launching it if it is closed. Named by a native operation's execution.capability.",
        "music.control": "Play, pause, skip or read what is playing in Music or Spotify; macOS asks once, from Gizmate, whether it may control that player. Named by a native operation's execution.capability.",
        "image.markup": "Show a picture over the screen for the person to draw on, and save the drawing beside it. Named by a native operation's execution.capability.",
        "watch.folder": "Notice when the contents of one folder the gizmo names change. Declared by a manifest whose lifecycle has onPathChange and watchPath; it reads the folder's own entries, not what is inside them.",
        "<native capability>": "capture.extract, image.markup, calendar.events, calendar.createEvent, window.place, system.appearance, system.open, app.activate, music.control, reminders.list, reminders.create, contacts.search, delivery.clipboard, delivery.notes, delivery.notification, delivery.speak, delivery.replace, delivery.reveal, delivery.annotate: named by a native operation's execution.capability and repeated in its capabilities array, or implied by an output's delivery.",
    ]

    /// What a model can answer with. A collection's items need id, type and
    /// value, a table columns and rows, and a model told only "collection"
    /// failed with "The data couldn't be read" (tester1 round 8 N5).
    static let promptOutputTypes: Set<GizmoDataTypeV2> = [.text, .markdown, .number, .boolean, .record, .annotations]

    /// The acquisitions whose image is a capture of this screen, the only
    /// pictures delivery annotate can place marks on.
    static let annotatedScreens: Set<String> = ["screen", "drawnScreen", "drawnScreenshot"]

    /// The wire shape a script writes for each type a prompt cannot return.
    static let promptRefusedShapes: [GizmoDataTypeV2: String] = [
        .collection: #"[{"id": "1", "type": "text", "value": "…"}]"#,
        .table: #"{"columns": [{"name": "date", "type": "text"}], "rows": [{"id": "1", "values": {"date": "…"}}]}"#,
        .annotations: #"[{"id": "1", "kind": "rectangle", "geometry": {"x": 0.1, "y": 0.2, "width": 0.05, "height": 0.04}}]"#,
        .file: #"{"path": "<a file under GIZMO_WORKSPACE>"}"#,
        .image: #"{"path": "<an image under GIZMO_WORKSPACE>"}"#,
        .audio: #"{"path": "<an audio file under GIZMO_WORKSPACE>"}"#,
        .video: #"{"path": "<a video under GIZMO_WORKSPACE>"}"#,
    ]

    static func validate(_ manifest: GizmoManifestV2) throws {
        let known = Dictionary(uniqueKeysWithValues: components.map { ($0.id, $0) })
        // inRow: inside a record of a list or grid whose items are state, where
        // a control may bind the row itself and write to it in place.
        func visit(_ views: [GizmoViewV2], inRow: Bool = false) throws {
            for view in views {
                guard let component = known[view.component] else { throw GizmoPlatformError.unsupportedCapability("component " + view.component) }
                for action in view.actions where !component.events.contains(action.event) {
                    throw GizmoPlatformError.unsupportedCapability("event " + action.event + " on " + view.component)
                }
                try validateConfig(view.config, of: "view \"\(view.id)\" (\(view.component))", against: component.config)
                if view.component == "timer" { try validateTimer(view, manifest: manifest) }
                if view.component == "chart" || view.component == "meter" { try validateGauge(view, manifest: manifest) }
                for control in view.controls {
                    try validateConfig(control.config, of: "control \"\(control.id)\"", against: controlConfig)
                    guard let binding = control.binding, binding.source == .input || binding.source == .state || (binding.source == .item && inRow) else {
                        if control.binding?.source == .item {
                            throw GizmoPlatformError.execution("control \"\(control.id)\" binds the row ({source: item}), which only a control inside a list or grid whose items are bound to state can do: the row is written back to that state by its id. Put the form among such a list's children, or bind the control to state.")
                        }
                        throw GizmoPlatformError.unsupportedCapability("editable control binding on " + control.id)
                    }
                    if (control.kind == .file || control.kind == .drop), binding.source != .input {
                        throw GizmoPlatformError.unsupportedCapability("File controls must bind to a named file/image input; an operation can then update app state.")
                    }
                }
                let rows = ["list", "grid"].contains(view.component) && view.bindings["items"]?.source == .state
                try visit(view.children, inRow: inRow || rows)
            }
        }
        try visit(manifest.views)
        try GizmoRenderCheck.validate(manifest)
        try validateDisclosure(manifest)
        try validateLifecycleAcquisitions(manifest)
        try validateTimerEnd(manifest)
        for operation in manifest.operations {
            for input in operation.inputs {
                // Which port, which operation and what exists, like every
                // other refusal, not "does not provide input clipboard"
                // (tester1 round 10 N3).
                for acquisition in input.acquisition where !acquisitions.contains(acquisition) {
                    throw GizmoPlatformError.execution("input \"\(input.name)\" of operation \"\(operation.id)\" asks for acquisition \"\(acquisition)\", which does not exist. The acquisitions are \(acquisitions.joined(separator: ", ")); capabilities_list describes each. Call gizmos_stage again.")
                }
                // The front window is one record; a text port would refuse it at
                // the first run, after the build.
                // The clipboard is its text, or one record with the change count.
                if input.acquisition.contains(ClipboardAcquisition.acquisition), input.multiple || ![.text, .markdown, .record].contains(input.type) {
                    throw GizmoPlatformError.execution("input \"\(input.name)\" of operation \"\(operation.id)\" acquires clipboard, which supplies the copied text (declare it as type text) or one record \(ClipboardAcquisition.shape) (declare it as type record), not multiple.")
                }
                // The trigger fills image with the copied picture, one image value.
                if manifest.lifecycle?.onClipboardChange == operation.id, input.name == "image", input.type != .image || input.multiple {
                    throw GizmoPlatformError.execution("input \"image\" of operation \"\(operation.id)\", which lifecycle onClipboardChange runs, is filled with the copied picture as one image value; declare it as type image, not multiple.")
                }
                // The trigger fills file with where the person keeps the copied
                // file, so it is a record: a file port would copy every copied
                // video into the run's workspace.
                if manifest.lifecycle?.onClipboardChange == operation.id, input.name == "file", input.type != .record || input.multiple {
                    throw GizmoPlatformError.execution("input \"file\" of operation \"\(operation.id)\", which lifecycle onClipboardChange runs, is filled with the copied file as one record \(GizmoClipboardTrigger.fileShape); declare it as type record, not multiple. It is not a file port: a file port is copied into the run's workspace, and a history of copied files must not duplicate them.")
                }
                if input.acquisition.contains(FrontWindowReader.acquisition), input.type != .record || input.multiple {
                    throw GizmoPlatformError.execution("input \"\(input.name)\" of operation \"\(operation.id)\" acquires frontWindow, which supplies one record \(FrontWindowReader.shape); declare it as type record, not multiple.")
                }
                if input.acquisition.contains(LocaleAcquisition.acquisition), input.type != .record || input.multiple {
                    throw GizmoPlatformError.execution("input \"\(input.name)\" of operation \"\(operation.id)\" acquires locale, which supplies one record \(LocaleAcquisition.shape); declare it as type record, not multiple.")
                }
                if input.acquisition.contains(PowerAcquisition.acquisition), input.type != .record || input.multiple {
                    throw GizmoPlatformError.execution("input \"\(input.name)\" of operation \"\(operation.id)\" acquires power, which supplies one record \(PowerAcquisition.shape); declare it as type record, not multiple.")
                }
            }
            if operation.execution.runtime == .prompt, let output = operation.outputs.first(where: { !promptOutputTypes.contains($0.type) }) {
                // A python operation beside the prompt cannot take its text in
                // the same run: operations never chain (tester1 round 9 N2).
                let shape = promptRefusedShapes[output.type] ?? "{…}"
                throw GizmoPlatformError.execution("output \"\(output.name)\" of prompt operation \"\(operation.id)\" is a \(output.type.rawValue), and a prompt answers in text: a model writes text, markdown, a number, a boolean, a record (a JSON object whose fields the instruction names) or annotations over an image input, not the wire shape a \(output.type.rawValue) needs. Either declare it {\"name\": \"\(output.name)\", \"type\": \"text\"} (or markdown, or a record with its fields in the instruction), or make \"\(operation.id)\" a python operation, execution {\"runtime\": \"python\", \"entry\": \"main.py\"}, whose script writes the \(output.type.rawValue) itself: {\"outputs\": {\"\(output.name)\": \(shape)}}. Operations never chain, so a prompt's output cannot feed a python operation in the same run; in an app, a later run can take it through an action's inputs {\"<port>\": {\"source\": \"output\", \"operation\": \"\(operation.id)\", \"name\": \"\(output.name)\"}}. Call gizmos_stage again.")
            }
            if operation.execution.runtime == .prompt, let output = operation.outputs.first(where: { $0.type == .annotations }),
               !operation.inputs.contains(where: { $0.type == .image }) {
                throw GizmoPlatformError.execution("output \"\(output.name)\" of prompt operation \"\(operation.id)\" is annotations, marks placed in fractions of an image the model sees, and the operation has no image input. Add one, {\"name\": \"screen\", \"type\": \"image\", \"acquisition\": [\"screen\"]}, or declare the output text, and call gizmos_stage again.")
            }
            if let output = operation.outputs.first(where: { $0.delivery == .annotate }),
               !operation.inputs.contains(where: { $0.type == .image && !Set($0.acquisition).isDisjoint(with: annotatedScreens) }) {
                throw GizmoPlatformError.execution("output \"\(output.name)\" of operation \"\(operation.id)\" has delivery annotate, which draws over the screen the run captured, and no image input of the operation acquires \(annotatedScreens.sorted().joined(separator: ", ")). Add {\"name\": \"screen\", \"type\": \"image\", \"acquisition\": [\"screen\"]} (or drawnScreen, to let the person circle what they mean first), and call gizmos_stage again.")
            }
            if operation.execution.runtime == .python {
                if let timeout = operation.execution.config["timeoutSeconds"] {
                    try validateTimeout(timeout, operationID: operation.id, background: GizmoPythonExecutor.isBackground(operation))
                }
                if let value = operation.execution.config[GizmoPythonExecutor.backgroundKey], value.boolValue == nil {
                    throw GizmoPlatformError.execution("operation \"\(operation.id)\": config.background is \(value.platformPreview), and it is true or false: true for work too long to wait for, which gizmos_run starts and runs_inspect watches. Call gizmos_stage again.")
                }
            }
            if operation.execution.runtime != .python, operation.execution.config[GizmoPythonExecutor.backgroundKey] != nil {
                throw GizmoPlatformError.execution("operation \"\(operation.id)\": config.background is a python key, and this operation runs \(operation.execution.runtime.rawValue). A prompt answers in one reply and a native capability does one thing, so neither is long enough to watch. Remove it and call gizmos_stage again.")
            }
            if operation.execution.runtime == .prompt {
                // A misspelt key was ignored in silence before; a prompt's one
                // key names the slot it runs on, so a wrong one is refused here.
                if let key = operation.execution.config.keys.sorted().first(where: { $0 != GizmoPromptModelTier.configKey }) {
                    throw GizmoPlatformError.execution("operation \"\(operation.id)\": a prompt takes config key \(GizmoPromptModelTier.configKey) alone, the Settings › Models slot it runs on (\(GizmoPromptModelTier.names)); \"\(key)\" is not one. Remove it and call gizmos_stage again.")
                }
                if let value = operation.execution.config[GizmoPromptModelTier.configKey],
                   value.stringValue.flatMap(GizmoPromptModelTier.init(rawValue:)) == nil {
                    throw GizmoPlatformError.execution("operation \"\(operation.id)\": config.model is \(value.platformPreview), not one of \(GizmoPromptModelTier.names), the three Settings › Models slots. Use one of them, or omit it for fast, and call gizmos_stage again.")
                }
            }
            if operation.execution.capability == "delivery.speak" {
                do {
                    _ = try GizmoSpeechRate(config: operation.execution.config["rate"])
                    _ = try GizmoSpeechLanguage.code(config: operation.execution.config["language"])
                } catch { throw GizmoPlatformError.execution("operation \"\(operation.id)\": \(error.localizedDescription) Fix the key and call gizmos_stage again.") }
            }
            if operation.execution.runtime == .native, let capability = operation.execution.capability,
               capability != legacyCapability {
                guard let contract = nativeCapabilities[capability] else {
                    throw GizmoPlatformError.execution("operation \"\(operation.id)\" runs native capability \"\(capability)\", which does not exist. The native capabilities are \(nativeCapabilities.keys.sorted().joined(separator: ", ")); capabilities_list says what each takes and returns. Call gizmos_stage again.")
                }
                try validate(operation, against: contract, capability: capability)
            }
            if operation.execution.runtime != .native, let capability = operation.capabilities.first(where: { nativeCapabilities[$0] != nil }) {
                throw misplacedNativeCapability(capability, operation: operation)
            }
        }
        // Declared once for the whole package, a native name is only the
        // declaration of an operation that runs it; alone it ran nothing.
        let performed = Set(manifest.operations.compactMap { $0.execution.runtime == .native ? $0.execution.capability : nil })
        if let capability = manifest.capabilities.first(where: { nativeCapabilities[$0] != nil && !performed.contains($0) }),
           let operation = manifest.operations.first(where: { $0.execution.runtime != .native }) {
            throw misplacedNativeCapability(capability, operation: operation)
        }
            try validateSecrets(manifest)
        try validateWatch(manifest)
    }

    /// A watch is something the person is asked about, so it is declared the
    /// way every other such thing is: an undeclared one would run without the
    /// card ever naming the folder.
    static func validateWatch(_ manifest: GizmoManifestV2) throws {
        let capability = "watch.folder"
        let watches = manifest.lifecycle?.watch != nil && manifest.lifecycle?.onPathChange != nil
        if watches, !manifest.capabilities.contains(capability) {
            throw GizmoPlatformError.execution("lifecycle watches \(manifest.lifecycle?.watch?.path ?? "a folder"), so the manifest's capabilities must name \(capability): the person is told which folder a gizmo watches before it does. Add it and call gizmos_stage again.")
        }
        if !watches, manifest.capabilities.contains(capability) {
            throw GizmoPlatformError.execution("capabilities names \(capability), but no lifecycle onPathChange and watch say which folder to watch, so nothing would ever watch anything. Add them, or drop the capability, then call gizmos_stage again.")
        }
    }

    /// A secret is a name in an environment, so it has an environment's
    /// rules; and only a script is handed one, so a prompt or a native gizmo
    /// declaring one has asked for something nothing will ever read. Both are
    /// worth a sentence at staging rather than a key the person sets and no
    /// run ever sees.
    static func validateSecrets(_ manifest: GizmoManifestV2) throws {
        guard !manifest.secrets.isEmpty else { return }
        if let bad = manifest.secrets.first(where: { !GizmoSecretStore.isValidName($0) }) {
            throw GizmoPlatformError.execution("secrets names \"\(bad)\", which is not a name a secret can have: uppercase letters, digits and underscore, 1 to 64 of them, not opening with a digit or an underscore, because the script is handed it as an environment variable. Rename it and call gizmos_stage again.")
        }
        if Set(manifest.secrets).count != manifest.secrets.count {
            throw GizmoPlatformError.execution("secrets names the same secret twice; each is one environment variable, so list each name once, then call gizmos_stage again.")
        }
        guard !manifest.operations.contains(where: { $0.execution.runtime == .python }) else { return }
        throw GizmoPlatformError.execution("secrets names \(manifest.secrets.joined(separator: ", ")), but no operation runs python, and a script is the only runtime handed an environment: a prompt reads its instruction and a native capability takes its declared inputs. Drop secrets, or give the operation that needs the key runtime python, then call gizmos_stage again.")
    }

    /// A native catalog name declared where no native operation runs it
    /// staged, previewed "succeeded" and copied nothing (tester1 round 3 F2).
    private static func misplacedNativeCapability(_ capability: String, operation: GizmoOperationV2) -> GizmoPlatformError {
        let runtime = operation.execution.runtime.rawValue
        let fix: String
        if let delivery = GizmoDeliveryV2.allCases.first(where: { GizmoPlatform.capability(of: $0) == capability }) {
            let (types, what, name): ([GizmoDataTypeV2], String, String) = switch delivery {
            case .calendar: ([.record], "record", "event")
            case .reveal: ([.file, .image, .audio, .video, .text], "file or path", "file")
            case .annotate: ([.annotations], "marks", "marks")
            default: ([.text, .markdown], "text", "result")
            }
            let port = operation.outputs.first { types.contains($0.type) && !$0.multiple }
            fix = "To send this operation's \(what) there, put it in delivery on the output port: {\"name\": \"\(port?.name ?? name)\", \"type\": \"\(port?.type.rawValue ?? types[0].rawValue)\", \"delivery\": \"\(delivery.rawValue)\"}"
        } else {
            fix = "To use it, add an operation with execution {\"runtime\": \"native\", \"capability\": \"\(capability)\"} and \"capabilities\": [\"\(capability)\"]"
        }
        return .execution("operation \"\(operation.id)\" runs \(runtime), and capabilities names \(capability), which only a native operation performs, so this operation would never do it. \(fix), and remove \(capability) from capabilities. Call gizmos_stage again.")
    }

    /// A config key the component does not list is refused with the keys it
    /// does, and the reason: an agent that wrote config.color learns the rule
    /// from the reply, not from a view that silently ignored it.
    private static func validateConfig(_ config: [String: GizmoValueV2], of subject: String, against allowed: [String: String]) throws {
        for key in config.keys.sorted() where allowed[key] == nil {
            let takes = allowed.isEmpty ? "takes no config keys" : "takes config keys " + allowed.keys.sorted().joined(separator: ", ")
            throw GizmoPlatformError.execution("\(subject) \(takes); \"\(key)\" is not one. There is no styling: every component draws itself through Gizmate's own kit, so remove the key and call gizmos_stage again.")
        }
    }

    /// A timer counts only while startedAt is a number or until holds an
    /// instant (the kit's timer reads nothing else), so one that binds
    /// neither, or binds startedAt or elapsed to a state key whose default
    /// is neither a number nor null, or until to one whose default is no
    /// instant, draws a readout that never moves. The default is known at
    /// staging, so staging says so; both staged before (tester1 round 16
    /// N10).
    static func validateTimer(_ view: GizmoViewV2, manifest: GizmoManifestV2) throws {
        let subject = "view \"\(view.id)\" (timer)"
        let startedAt = view.bindings["startedAt"], until = view.bindings["until"]
        guard startedAt != nil || until != nil else {
            throw GizmoPlatformError.execution("\(subject) binds neither startedAt nor until, so nothing can start it: the readout counts up from the instant startedAt holds, or down to the one until holds. Bind startedAt to a state key ({\"source\": \"state\", \"path\": [\"startedAt\"]}) that the start button's operation sets to time.time() and the stop button's sets back to null, and elapsed to the key holding the seconds counted before it; or bind until to a state key holding the instant a countdown ends (seconds since 1970 or an ISO 8601 date), then call gizmos_stage again.")
        }
        if let until, until.source == .state, let state = manifest.state,
           let value = GizmoValuePath.read(state.defaultValue, path: until.path), value != .null, KitTimer.instant(from: value) == nil {
            throw GizmoPlatformError.execution("\(subject) binds until to state key \(until.path.joined(separator: ".")), whose default is \(value.platformPreview), \(value.kindName); the readout counts down only while until holds an instant, seconds since 1970 (python's time.time()) or an ISO 8601 date (2026-09-17T08:00:00+09:00). Default it to null (no countdown) or an instant and have the operation that starts the countdown write its end there, then call gizmos_stage again.")
        }
        for (name, binding) in [("startedAt", startedAt), ("elapsed", view.bindings["elapsed"])] {
            guard let binding, binding.source == .state, let state = manifest.state,
                  let value = GizmoValuePath.read(state.defaultValue, path: binding.path),
                  value.numberValue == nil, value != .null else { continue }
            let stopped = name == "startedAt" ? "null (stopped) or " : ""
            throw GizmoPlatformError.execution("\(subject) binds \(name) to state key \(binding.path.joined(separator: ".")), whose default is \(value.platformPreview), \(value.kindName); the readout counts only while startedAt is a number (seconds since 1970, python's time.time()) and shows elapsed only as one. Default it to \(stopped)a number and have the operation that starts the timer write the number there, then call gizmos_stage again.")
        }
    }

    /// A chart and a meter each draw one value and nothing else, so a view
    /// that binds none is a label over an empty frame — it staged happily
    /// and showed the person nothing. The shape is checked wherever staging
    /// can see it: a constant carries its value and a state binding has a
    /// default, while an output's value exists only once something has run,
    /// which is what the preview is for. The count is not checked, because a
    /// series an operation fills over time is empty before its first run.
    static func validateGauge(_ view: GizmoViewV2, manifest: GizmoManifestV2) throws {
        let subject = "view \"\(view.id)\" (\(view.component))"
        let chart = view.component == "chart"
        let wants = chart
            ? "an array of \(KitChart.minimumCount) to \(KitChart.maximumCount) finite numbers"
            : "a number from 0 through 1"
        guard let binding = view.bindings["content"] else {
            throw GizmoPlatformError.execution("\(subject) binds no content, so it has nothing to draw. Bind content to \(wants): a state key ({\"source\": \"state\", \"path\": [\"\(chart ? "series" : "fraction")\"]}), an output of an operation, or, inside a list or grid row, the item's own key ({\"source\": \"item\", \"path\": [\"\(chart ? "series" : "fraction")\"]}). Then call gizmos_stage again.")
        }
        let value: GizmoValueV2?
        switch binding.source {
        case .constant: value = binding.value
        case .state: value = manifest.state.flatMap { GizmoValuePath.read($0.defaultValue, path: binding.path) }
        default: return
        }
        guard let value, value != .null else { return }
        let fits = chart
            ? (value.arrayValue?.allSatisfy { $0.numberValue?.isFinite == true } ?? false)
            : KitMeter.fraction(from: value) != nil
        guard !fits else { return }
        let source = binding.source == .state ? "state key \(binding.path.joined(separator: "."))" : "a constant"
        let fix = chart
            ? "Default it to an empty array and have the operation that measures write the readings there"
            : "Default it to 0 and have the operation that measures write the fraction there, dividing a percent by a hundred where it knows it has one"
        throw GizmoPlatformError.execution("\(subject) binds content to \(source), whose value is \(value.platformPreview), \(value.kindName); it draws \(wants). \(fix), then call gizmos_stage again.")
    }

    /// The state key a countdown ends at: the first timer view's until
    /// binding to state, wherever it sits in the views. What onTimerEnd
    /// watches.
    static func countdownBinding(_ manifest: GizmoManifestV2) -> GizmoViewBindingV2? {
        func find(_ views: [GizmoViewV2]) -> GizmoViewBindingV2? {
            for view in views {
                if view.component == "timer", let until = view.bindings["until"], until.source == .state { return until }
                if let found = find(view.children) { return found }
            }
            return nil
        }
        return find(manifest.views)
    }

    /// onTimerEnd fires at the instant a timer view's until holds, so a
    /// manifest naming it with no such view names a trigger that never
    /// runs, and staging says so.
    static func validateTimerEnd(_ manifest: GizmoManifestV2) throws {
        guard let operationID = manifest.lifecycle?.onTimerEnd, countdownBinding(manifest) == nil else { return }
        throw GizmoPlatformError.execution("lifecycle onTimerEnd runs \"\(operationID)\" when a countdown ends, and no timer view binds until to a state key, so it would never run. Add a timer view with until bound to the state key holding the instant the countdown ends ({\"source\": \"state\", \"path\": [\"until\"]}), or remove onTimerEnd, then call gizmos_stage again.")
    }

    /// When each lifecycle trigger runs, for the refusal that says a trigger
    /// would ask the person; one entry per trigger the schema knows, and a
    /// parity test holds it to that list.
    static let lifecycleTriggerMoments: [String: String] = [
        "onMount": "every time the panel opens",
        "onRefresh": "every time the panel opens when there is no onMount, and every refreshIntervalSeconds while shown",
        "onUnmount": "every time the panel closes",
        "onInterval": "every interval, shown or not, with nobody there to answer",
        "onSchedule": "at the time of day it names, shown or not, with nobody there to answer",
        "onPathChange": "every time its folder changes, shown or not, with nobody there to answer",
        "onClipboardChange": "every copy, with nobody there to answer",
        "onTimerEnd": "when the countdown ends, shown or not, with nobody there to answer",
    ]

    static let screenAcquisitions: Set<String> = ["screenshot", "screenshotText", "screen", "drawnScreen", "drawnScreenshot"]

    /// The acquisitions that wait for the person: a panel, the microphone,
    /// a picker or a screen area. The rest read what the Mac already holds.
    static let personAcquisitions: Set<String> = ["ask", "dictation", "files", "screenshot", "screenshotText", "drawnScreen", "drawnScreenshot"]

    /// A lifecycle trigger binds no inputs, so an operation it runs acquires
    /// every unbound input at every run: an ask port there asked at every
    /// open, refresh or interval, and staged without a word although the
    /// guide says the trigger's operation reads state instead (tester1 round
    /// 17 N7). The clipboard trigger fills text and changeCount itself.
    static func validateLifecycleAcquisitions(_ manifest: GizmoManifestV2) throws {
        guard let lifecycle = manifest.lifecycle else { return }
        for (trigger, operationID) in lifecycle.triggers {
            guard let operationID, let operation = manifest.operation(id: operationID) else { continue }
            let when = lifecycleTriggerMoments[trigger] ?? "at every run"
                let filled: Set<String>
            switch trigger {
            case "onClipboardChange": filled = GizmoClipboardTrigger.filledInputs
            case "onPathChange": filled = GizmoPathTrigger.filledInputs
            default: filled = []
            }
            for input in operation.inputs where !filled.contains(input.name) {
                guard let acquisition = input.acquisition.first(where: personAcquisitions.contains) else { continue }
                throw GizmoPlatformError.execution("input \"\(input.name)\" of operation \"\(operation.id)\" acquires \(acquisition), which waits for the person, and lifecycle \(trigger) runs \"\(operation.id)\": a trigger binds no inputs, so it would ask \(when). Have \"\(operation.id)\" read the value from its state (state.\(input.name)) and declare no such port, and put the \(acquisition) port on an operation a button runs, which returns the state with \(input.name) set; then call gizmos_stage again.")
            }
        }
    }

    /// The guide's "must say so", checked (tester1 round 5 N9): a resident
    /// that keeps what the person copies or shows keeps their passwords too,
    /// and its name or summary is the only place the person reads that. Only
    /// the word can be checked, so the word is the rule.
    static func validateDisclosure(_ manifest: GizmoManifestV2) throws {
        let keepsScreen = manifest.experience == .app && manifest.state != nil
            && manifest.operations.contains { $0.inputs.contains { !screenAcquisitions.isDisjoint(with: $0.acquisition) } }
        let keepsClipboard = manifest.lifecycle?.onClipboardChange != nil
        guard keepsClipboard || keepsScreen else { return }
        guard !(manifest.name + " " + manifest.summary).localizedCaseInsensitiveContains("password") else { return }
        let what = keepsClipboard ? "everything you copy" : "what it captures from your screen"
        let why = keepsClipboard ? "its lifecycle runs onClipboardChange" : "it is an app with state whose input comes from the screen"
        throw GizmoPlatformError.execution("\(manifest.id) keeps \(what), because \(why), and that includes passwords; its name and summary do not say so. Add to its summary: \"Keeps \(what), passwords included.\" Then call gizmos_stage again.")
    }

    static func validateTimeout(_ value: GizmoValueV2, operationID: String, background: Bool = false) throws {
        let minimum = GizmoPythonExecutor.minimumTimeoutSeconds
        let maximum = GizmoPythonExecutor.maximumTimeoutSeconds(background: background)
        let problem: String
        if let seconds = value.numberValue {
            if seconds > Double(maximum) { problem = "above the maximum of \(maximum) seconds" }
            else if seconds < Double(minimum) { problem = "below the minimum of \(minimum) seconds" }
            else { return }
        } else { problem = "not a number of seconds" }
        throw GizmoPlatformError.execution("operation \"\(operationID)\": config.timeoutSeconds is \(value.platformPreview), \(problem). Use \(minimum) to \(maximum), or omit it for the default \(GizmoPythonExecutor.defaultTimeoutSeconds), and call gizmos_stage again.")
    }

    /// The static half of a native run, checked when a draft is staged so a
    /// port mistake is a named diagnostic here and never a run-time failure.
    /// Every problem at once, so one round trip fixes the operation (tester1 F11).
    static func validate(_ operation: GizmoOperationV2, against contract: NativeCapability, capability: String) throws {
        func list(_ ports: [NativePort]) -> String { ports.map(\.name).joined(separator: ", ") }
        // "text, markdown or image", not "text or markdown or image".
        func types(_ port: NativePort) -> String {
            let names = port.types.map(\.rawValue)
            return names.count > 1 ? names.dropLast().joined(separator: ", ") + " or " + names.last! : names.joined()
        }
        let inputs = Dictionary(uniqueKeysWithValues: contract.inputs.map { ($0.name, $0) })
        let outputs = Dictionary(uniqueKeysWithValues: contract.outputs.map { ($0.name, $0) })
        var problems: [String] = []
        for port in operation.inputs {
            guard let expected = inputs[port.name] else {
                problems.append("\(capability) reads inputs \(list(contract.inputs)); \"\(port.name)\" is not one of them"); continue
            }
            if !expected.types.contains(port.type) { problems.append("input \"\(port.name)\" of \(capability) is \(types(expected)), not \(port.type.rawValue)") }
            if port.multiple { problems.append("input \"\(port.name)\" of \(capability) takes one value, not multiple") }
        }
        let declared = Set(operation.inputs.map(\.name))
        for port in contract.inputs where !declared.contains(port.name) {
            problems.append("\(capability) needs input \"\(port.name)\" (\(types(port)))")
        }
        for port in operation.outputs {
            guard let expected = outputs[port.name] else {
                let allowed = contract.outputs.isEmpty ? "no outputs" : "outputs \(list(contract.outputs))"
                problems.append("\(capability) writes \(allowed); \"\(port.name)\" is not one of them"); continue
            }
            if !expected.types.contains(port.type) { problems.append("output \"\(port.name)\" of \(capability) is \(types(expected)), not \(port.type.rawValue)") }
            if port.multiple { problems.append("output \"\(port.name)\" of \(capability) is one value, not multiple") }
        }
        for key in operation.execution.config.keys.sorted() where contract.config[key] == nil {
            let allowed = contract.config.isEmpty ? "takes no config keys" : "takes config keys " + contract.config.keys.sorted().joined(separator: ", ")
            problems.append("\(capability) \(allowed); \"\(key)\" is not one")
        }
        guard problems.isEmpty else { throw GizmoPlatformError.execution("operation \"\(operation.id)\": " + problems.joined(separator: "; ")) }
    }

    /// Sent once, in the server's initialize instructions; capabilities_list
    /// and components_list point at it. Every sentence here answers something
    /// a stranger's agent had to guess (tester1 F3–F7, F10).
    static let authoringGuide = """
    A gizmo is a package: manifest.json plus optional files at relative paths. Operations have named typed inputs and outputs; views bind to them.
    Identity: id is yours to choose and the server never renames it; use <yourname>.<slug> (letters, digits, dot, underscore, colon, hyphen; tool.* and bundled.* are Gizmate's own). revision is a label you choose ("1", "2", …); a revision is immutable once activated, so a changed package needs a new one. origin is "user" for anything you make; only a shipped gizmo is re-staged with "bundled". icon is an SF Symbol name ("doc.on.clipboard", "character.book.closed") shown on the gizmo's ring slot and edge tab; it is not validated, and a name this Mac's SF Symbols lack shows "sparkles". For a gizmo that is a service with a mark of its own (Instagram, Notion), icon may instead be the relative path of an .svg among the package files ("icon.svg"), drawn on the edge tab in its own colours; staging refuses a path that is not among the files. A ring folder's icon is the same kind of name.
    Runtime prompt: instruction is the system prompt, or entry names a package file holding it (never both). Inputs are sent as text, except an image input, which is attached to the request for the model to look at (give it acquisition screenshot, screen, drawnScreen, drawnScreenshot or files); one text/markdown output comes back as plain text, any other output set as a JSON object keyed by output name. A prompt's outputs are text, markdown, number, boolean, record or annotations, and the instruction spells a record's fields and the object it returns ({"summary": "…", "target": {"id": "…"}}); an annotations output is marks placed on the operation's image input, whose format and coordinates Gizmate tells the model itself, so the instruction says only what to point at; a collection, table or file output is refused at staging: declare that output as text or markdown, or write the operation in python, whose script returns the shape itself. Operations never chain, so a prompt's output reaches a python operation only in a later run, through an app's action binding it ({source: output, operation, name}). A prompt runs on the Settings › Models slot its execution.config.model names, with that slot's model and thinking level, and config.model is a prompt's one config key: fast (the default) is the person's quick model, for a translation, a rewrite, a reply or a summary; standard is the model Ask uses, stronger and able to see, for an instruction that must be followed exactly (change nothing but the spelling, keep every fact, explain this regex correctly), for a record output, or for an image input; deep is the person's heaviest model, for reasoning over long text, slower and costlier, so name it only when the request says to think hard or standard was not enough. gizmos_run's reply names what a prompt ran on, model {slot, id, thinking, contextTokens}, so compare slots by what each answered rather than by guessing which model a slot holds. An input longer than the slot's model holds is never sent whole: the longest text among the inputs (a text port's value, or one field of a record, a frontWindow record's text) is cut to fit the model's context (contextTokens, \(GizmoPromptExecutor.charactersPerToken) characters a token, a quarter kept for the answer) less the instruction and the other inputs, which are sent whole ahead of it (the record's title and url reach the model whatever its text's length), the prompt ends with a line saying where the cut is, and the reply's warnings says input "page.text" truncated to N characters of M, so a long page is answered from its start with the instruction and its link intact rather than from whatever fragment the model kept; a request that must see a whole long page names a slot whose model holds it (options.models in settings_inspect gives each model's contextTokens). The person's slots decide which model each is, so an image input needs a vision model in the slot the prompt names, and staging refuses one while that model cannot see. Every prompt is told the current local date, weekday, time and time zone before its instruction, then today and the next seven days each with its weekday, so \"next Friday\", \"on Monday\" and \"tomorrow at 3\" are looked up rather than counted and resolve the same on any model (\"next Friday\" is the first Friday after today); an instruction never has to supply them. The prompt is also told these are context for a date the person wrote, never something to add, so an answer gains no date, weekday or time that the input does not name and the instruction does not ask for.
    Runtime python: entry is a PEP 723 script and the only file uv runs. Read JSON from os.environ['GIZMO_INPUT_FILE']: {protocolVersion, runID, operationID, inputs, state}. Write JSON to os.environ['GIZMO_RESULT_FILE']: {outputs: {name: value}, state?: newState}. stdout/stderr are logs, never results: gizmos_run's reply carries their last 4 KB as logs (logsCut says when the start was cut), and a failed run's error ends with them. To refuse an input, exit non-zero with one plain sentence on stderr (raise SystemExit(\"No amount in the selection.\")): the run fails with \"Script exited with status 1.\" and the last 4 KB of that output, which is also what the person reads in the error Gizmate shows them, so an uncaught exception shows them its traceback. Create output files under GIZMO_WORKSPACE and return absolute paths. A file the person asked for somewhere else (a zip on their Desktop, a folder they named) is written there by the script and returned as a text output holding its path: a file output must be under GIZMO_WORKSPACE, and one outside fails the run. A key the script needs (a third party's API token) is not written into it and not kept in state, which every connected agent reads: name it in the manifest's secrets and the script reads it from os.environ, the person or their agent having stored it once with gizmos_secret. A run whose declared secret has no value fails before the script starts and names that call. config.timeoutSeconds is the one python config key: the seconds before the script is stopped, default \(GizmoPythonExecutor.defaultTimeoutSeconds), from \(GizmoPythonExecutor.minimumTimeoutSeconds) to at most \(GizmoPythonExecutor.maximumTimeoutSeconds); a value outside that range is refused at staging. config.background is the other python config key: true for work too long to wait for (a download, a folder of videos, a watch that runs for an hour). gizmos_run then starts the run and answers with its runID instead of waiting, runs_inspect reports its status, its progress and, once it succeeds, its artifacts, and runs_cancel stops it; config.timeoutSeconds may then go up to \(GizmoPythonExecutor.maximumBackgroundTimeoutSeconds) seconds rather than \(GizmoPythonExecutor.maximumTimeoutSeconds), since nothing is blocked on it. The script says how far it has got by writing {\"fraction\": 0.4, \"note\": \"12 of 30\"} to os.environ['GIZMO_PROGRESS_FILE'] whenever it likes, a file rather than a line on stdout because stdout is the run's log. Nothing survives Gizmate closing: a run still going then ends, and the next launch marks it failed, so a background gizmo the person should hear about declares an output with delivery notification rather than assuming somebody is watching. Activation still needs a preview that succeeded, so preview a background operation and watch that run to succeeded before gizmos_activate. The script runs with the user's own file and network access; the user is asked to allow it once per package. Never drive another application from the script with AppleScript or osascript: macOS answers with an Automation prompt in the terminal's name, which no agent can answer, no headless preview can pass, and which outlives the run; read what the front application shows through the selection or the frontWindow acquisition instead. Staging refuses a script that runs AppleScript (osascript, NSAppleScript), drives an application through Scripting Bridge, loads a private framework, calls Accessibility (AXUIElement), posts keyboard or mouse events (CGEventPost, pyautogui, pynput) or opens a URL or file through the open command (by name or at /usr/bin/open, in a list or a shell string), webbrowser or NSWorkspace, and names the line and the capabilities_list entry that does the job, or says no entry does. Nothing it starts outlives the run: when the script exits, fails or times out, every process still in its process group or still working in GIZMO_WORKSPACE is stopped, so a detached background job is not a way to act later; an app's lifecycle onInterval is.
    Runtime native: execution.capability names one entry of capabilities_list's native catalog and the operation's capabilities array repeats it; there is no entry or instruction. Declare each input the capability lists, by that name and one of its types, never multiple; declare any subset of its outputs (the rest are dropped). Only the config keys the capability lists are accepted. delivery.clipboard reads one input named text, a text or an image value (a picture is put on the clipboard as PNG and TIFF), delivery.notes, delivery.notification, delivery.speak and delivery.replace one text input named text, and delivery.reveal one input named file, a file value or a text path; each writes the same value to an output of that name if one is declared.
    Runs: one run executes exactly one operation, and operations never chain: no output feeds another operation's input in the same run. The Ring and a shortcut run a tool's first operation; an app opens its views instead (onMount runs), and a button or form runs the operation its action names. gizmos_run without operationID runs the first operation, as the Ring does. Its reply is the run, the artifacts it produced (artifacts_list with runID lists them again later), logs for a python operation, and deliveries.
    Delivery: an output of one text or markdown value may carry delivery clipboard, replace, speak, notes or notification (a macOS notification titled with the gizmo's name: how a reminder or an alert reaches the person with no window open, and the only way a gizmo notifies), and an image output may carry delivery clipboard too, the picture put on the clipboard as PNG and TIFF. A record output may carry delivery calendar: the run adds the event the record describes, in the shape calendar.createEvent takes (\(CalendarEventDraft.shape); start as \(CalendarEventDraft.dateShapes)), so a prompt that fills that record from the selection and the calendar write are one run of one gizmo. A file, image, audio or video output, or a text output holding the path of a file or folder on this Mac, may carry delivery reveal: the run shows it in Finder, selected in its folder (a file output where Gizmate keeps it, a text path where the script wrote it), so a script that saved files into a dated folder on the Desktop returns that folder's path as a text output with delivery reveal and the person sees it, in the same run; a text output with reveal whose path does not exist fails the run. An annotations output may carry delivery annotate: the run draws its marks (ellipse, rectangle, arrow, label, in fractions of the image) on the person's screen, over the screen the operation's screen, drawnScreen or drawnScreenshot image input captured, the overlay Ask draws, until Escape or the next drawing; a run over MCP skips it and its marks are in the reply. It is how a gizmo points at something on the screen rather than describing where it is; the operation's other outputs still open the result window beside it. speak reads the text in its own language, with a macOS voice picked for it (Korean in a Korean voice, and the language's own region's voice, fr-FR before fr-CA, unless the person's languages name a region) or with OpenAI's voice when the person turned that on in Settings › General; a text in a language no installed voice speaks is not read at all, never in another language's voice, and the deliveries entry says delivered false with reason no voice installed for that language and where to add one (System Settings › Accessibility › Spoken Content › System Voice › Manage Voices); a short text the detector is unsure of (OK, a name) is read in the person's own language rather than a guess, and a native delivery.speak operation also takes config language, a BCP 47 code (ko, en-GB, zh-Hans) that fixes the language when the gizmo knows it, and config rate slow, normal or fast, or the synthesizer's number from 0 to 1. When the operation succeeds, that value also goes there in the same run, through the same action as delivery.clipboard, delivery.replace, delivery.speak, delivery.notes or delivery.notification, so a prompt or python operation that produces text and puts it somewhere is one operation, not two. replace types over the selection the Ring or shortcut run started from, by pasting into that application and then putting the person's clipboard back. Gizmate cannot see whether the paste landed: over text the person cannot edit there (a web page, a PDF, a sent message) nothing changes and nothing says so: the deliveries entry still says delivered, and a tool whose every output has a delivery opens no result window, so its text is then kept only as the run's artifact. A run over MCP has no selection, so it skips replace and its reply's deliveries says so, and the output's artifact in that reply is the text it would have typed (a delivery.replace operation shows it when it declares its text output). A preview delivers for real: it copies, speaks and saves the note, a delivery.reveal operation opens Finder on the person's screen, a system.open operation opens its page or file there, and window.place and system.appearance act on the person's window and Mac (System actions, below). The reply's deliveries has one entry for each delivery an output or a native delivery operation made: delivered, and noteID for notes, title for notification, bytes for clipboard, path for reveal, engine, voice, voiceLanguage, language and rate for speak, or reason when it was skipped: a replace over MCP, an empty output, or a speak with no voice for its language. An output of no text (empty, or only whitespace) delivers nothing: its artifact is kept, its delivery is skipped, the deliveries entry says delivered false with reason empty output, and from the Ring the toast says so instead of saved or copied. That is how a prompt declines a run: told to answer with nothing when there is nothing to do (a page summary pressed over an app that is not a browser), it answers with nothing and no empty note lands; a script declines by exiting non-zero. A lifecycle run delivers the same way, with nobody to reply to. From the Ring, a tool with no views whose every output has a delivery confirms briefly instead of opening a result window, and so does one that declares no outputs: a native action says its own line (Opened https://example.com/ in Safari.), anything else its name and done. So a system.open, window.place or system.appearance tool whose action is the whole result declares no outputs; one that declares text opens a result window holding the line. Over MCP the reply of a run that declares no outputs carries confirmation: the same line as text, beside what the action recorded (system.open: url or path, and app; window.place: app and region; system.appearance: mode and dark; a delivery operation: what its deliveries entry says, and for a replace a run over MCP skips, the reason as the line).
    Calendar and reminders: calendar.events and reminders.list read what is coming, calendar.createEvent and reminders.create add one. A reminder differs from an event in the way that matters to a request: an event has a start and an end and a reminder has a title and, often, no date at all, so reminders.list returns the undated ones too unless config.undated says not to, and a to-do list that left them out would answer the wrong question. Both pairs ask macOS once, from Gizmate. contacts.search looks somebody up in the address book by name, organization or nickname, and asks once in the same way. Mail and Messages are not in the catalog, so a request to send one cannot be built yet.

    System actions: window.place moves and sizes the front window to a named region of its screen (an input region, with a defaultValue for a fixed tool), through the Accessibility Gizmate holds; it is the way to arrange windows, never Accessibility calls from a script. system.appearance switches light, dark or toggle (an input mode) through System Events, with the Automation prompt raised once by Gizmate itself; never a private framework or osascript from a script. Neither has a dry run: a preview of window.place moves the person's front window (an agent's own terminal, when that is in front) and a preview of system.appearance switches the whole Mac's appearance, so an agent previews them on purpose and, having switched the appearance to see that it works, switches it back. While the screen is locked both refuse and say so: the front application is then loginwindow, and nothing the person cannot see is moved or switched. app.activate brings one application to the front, launching it when it is closed (an input app, a name as the Mac shows it or a bundle id), and refuses on a locked screen for the same reason; it raises no prompt, since it is not an Apple event. music.control plays, pauses, skips or reads what is playing in Music or Spotify (an input action, an optional input app), through each player's own scripting dictionary, with the Automation prompt raised once by Gizmate; a player that is not running is never started to be controlled, since starting one to pause it would begin playing something nobody asked for, so the run fails saying so. Those two are the whole of driving another application: there is no clicking a menu item by title and no sending keystrokes, because a menu title is localised and moves between versions, so a wrong one does nothing rather than failing, and a request that needs one cannot be built yet rather than being built confidently wrong. system.open opens the target input, a URL or a file, in its default application or in the one config.app names (a name as Finder shows it, a bundle id or a .app path): a text target is a URL (the first scheme://… in the text, so a link among other words opens; mailto: and tel: too), a bare domain given https://, or the path of a file or folder on this Mac, and a file target opens at the person's own originalPath; give the input acquisition clipboard or selection to open what the person copied or selected. A preview opens it for real, on the person's screen. It is the way to open anything; never open or webbrowser from a script. image.markup shows a picture that already exists (the image input) over the screen for the person to draw on with the red pen, the picture with the drawing coming back as its image output and saved beside the person's own file as \"<name> marked\", never over it: a resident's card that runs it with the item's picture is how \"press one and draw on it\" is built. Not in the catalog, on purpose: the Wi-Fi network's name, which macOS gives only to an app holding Location permission, and a menu bar tool does not ask for the person's location to show a network name; a request for it is not built, and the reply says so by name.
    Capabilities: a native operation's capabilities array must name the native capability it runs, and only a native operation may name one: a native name on a prompt or python operation is refused at staging, because that operation would never perform it (give its output a delivery instead). Nothing else needs declaring: execution.trusted-local is implied by runtime python, input.<acquisition> by an input's acquisition list, delivery.<name> by an output's delivery, and the user is asked for each on first use. Any other string you list (network.http) is informational.
    Acquisition: when an input has no binding and no default, the Mac supplies it in the order listed: selection = the text selected in the front app, exactly as selected (its lines, indentation and blank lines kept; line endings as \n), so the text a preview passes inline is what a Ring run gets; clipboard = the clipboard's text, or one record {text, changeCount} when the port is a record (text absent when it holds none); ask = a text prompt panel; dictation = the microphone; finderSelection = the files selected in Finder (or file URLs copied from it; arrays when multiple); files = an open panel (arrays when multiple); screenshot = a screen area as an image; screenshotText = a screen area read by OCR, as text; screen = the display under the pointer as one image at its native pixels, asking nothing, so an operation onInterval runs may take it (its app then keeps what it captures and must say so); drawnScreen = a drawing over the screen as an image; drawnScreenshot = an area the person drags, then draws on, cut to that area, as an image; frontWindow = the front application, read through Accessibility, as one record \(FrontWindowReader.shape): its name, bundle id and focused window's title, url and text only when it is a browser (Safari, Chrome and the Chromium family, Arc, Aside, Zen, Firefox) showing a page, text being the page's readable text as the browser exposes it to Accessibility (what a person reading the page sees, a page behind a login included, up to \(BrowserPageReader.recordCharacterLimitText) characters), textNote saying when the rest was cut or why there is no text (the app is no browser, or the page has none), and in Finder path, the folder its front window shows, and selection, the selected items' paths (an array, empty when none); declare that input as type record, and give a prompt that summarises or translates the page that record, since the text reaches it as part of the JSON; locale = the Mac's Language & Region settings, as one record \(LocaleAcquisition.shape): identifier (ko_KR), language (ko) and languages (the preferred list, first first), region (KR), timeZone (Asia/Seoul) and utcOffset (+09:00), measurementSystem (metric, us or uk), temperatureUnit (celsius or fahrenheit), uses24HourTime, currency (KRW), firstWeekday (monday) and decimalSeparator, read from the Mac and asking nothing; declare that input as type record; power = the Mac's battery, as one record \(PowerAcquisition.shape): percent (0 to 100), charging, pluggedIn, fullyCharged, minutesRemaining (to full while charging, to empty on battery; absent while macOS is still working it out or nothing is being counted, as when plugged in and full or held below full by optimized charging), lowPowerMode and health (Good, Fair, Poor, when reported), read through IOKit and asking nothing, so the operation onInterval runs may read it and a battery resident needs no pmset; declare that input as type record, and on a Mac with no battery capabilities_list lists it unavailable. It says nothing about where the person is, since Gizmate holds no location: a request that needs a place (the weather for my city) asks the person once through an ask port and keeps the answer in state. A lifecycle trigger binds no inputs, and an ask port asks at every run of its operation, so the operation onMount, onRefresh or onInterval runs declares no ask port and reads the place from its state (state.city), and the ask port ({name: city, type: text, acquisition: [ask]}) goes on an operation a button runs, which returns the state with city set: the first press asks, every later run of either reads state.city, and until then the lifecycle run says to press the button. This happens whichever surface started the run. A run over MCP is headless: nothing that needs the person or their screen is acquired and no result window or panel opens; locale and power, which ask nobody, are read as on the Mac. Pass every other required input yourself, as the value its source would give: text for selection, clipboard, ask, dictation and screenshotText, an image {path} for screenshot, screen, drawnScreen and drawnScreenshot, file values for finderSelection and files, a record for frontWindow (and one for locale or power only to run as another Mac would). That is how a dictation or selection gizmo is previewed; a run missing an input fails at once and names it. On the Mac, dictation transcribes through OpenAI's realtime model (it needs an OpenAI key in Settings › Providers), detects the language itself, and ends when the person clicks the recording indicator.
    experience: a tool runs when invoked and shows its result; an app resides, with state and views. Either can take a ring slot; only an app can be placed on an edge. An app needs at least one view, and staging refuses one without: a watcher with nothing else to show (a lifecycle that saves notes or copies) declares one text view bound to a state field saying what it did ("Saved 3 titles") and is placed like any app, since a trigger runs only while its app is placed. An app may declare no operation at all: one whose views show its state and whose form writes it (a word of the day typed into a text control bound to state.word, shown by a text view bound to the same key) is state alone, staged with operations [], changed by the person's Save or an agent's state_update, and gizmos_run renders it instead of running anything: its reply is what the views show from the state, with no run, and for a draft that render is the passing preview gizmos_activate needs; a tool needs at least one operation, the first being what the Ring and a shortcut run.
    Placement (workspace_apply at the revision workspace_inspect returned): the root ring holds \(RingLayout.capacity(atDepth: 0)) slots, index 0 to \(RingLayout.capacity(atDepth: 0) - 1); a folder in a root slot holds \(RingLayout.capacity(atDepth: 1)); a folder inside that folder holds \(RingLayout.capacity(atDepth: 2)), and folders nest no deeper. path is folder ids from the root, never names: [] for the root ring, [folderID] for a folder in a root slot, [folderID, childID] for a folder inside it. setRingSlot puts item at index and replaces whatever was there, an empty slot or an item; it never inserts or shifts, and an index past the current slots is padded with empty ones. A full ring or folder grows through a folder: upsertFolder {id, name, icon, slots} makes or replaces it, and a {kind: folder, id} slot shows it. Edges: top holds one gizmo, left and right any number, in the order setEdge lists them, and setEdge replaces that edge's whole list, so setEdge top with a new gizmo takes the old one off, and a gizmo leaving an edge loses its dismissal; the result's displaced names each gizmo that left the edges, what was cleared, and whether it is still reachable. A gizmo sits on one edge at most. An edge takes apps only, each a tab that opens its views; setEdge with a tool is refused, and a tool goes on the ring. workspace_inspect names any tool still left on an edge under unrenderable, with the operations that move it.
    Lifecycle (apps): onMount runs when the app is shown, onRefresh when the app is shown if it has no onMount and every refreshIntervalSeconds (1…86400) while shown, onUnmount when hidden; there is no refresh button, so an app is current without a tap; onInterval runs its operation every intervalSeconds (1…86400) while the app is installed and placed on the ring or an edge, shown or not, on a timer Gizmate owns: the first run comes one interval after it is placed, and a draft never runs it, so preview the operation itself with gizmos_run; it is the trigger for keeping time while hidden (a run still going at its next due time is not stacked); onSchedule runs its operation at a time of day rather than every so often, schedule being {at: \"09:00\", days: [\"monday\", ...]}, HH:MM on a 24 hour clock read in the Mac's own time zone and an empty or absent days meaning every day, so \"every weekday at nine\" is two fields rather than an onInterval of 60 that looks at the clock and does nothing 1,439 times out of 1,440; nothing runs while the Mac sleeps or Gizmate is closed, so a time that passed while it was off runs once at the next launch, not once per day missed, and a gizmo placed after this morning's time does not run this morning; onPathChange runs its operation shortly after the folder watch.path names is added to, emptied or renamed in, absolute or starting with ~/ and existing when the draft is staged, the manifest declaring watch.folder so the person is told which folder before it watches: the folder's own entries and not what is inside them, one run per burst rather than one per file, and an input named path is filled with the folder so the script does not repeat it and works out what changed from its own state; onTimerEnd runs its operation once when the countdown a timer view's until binds reaches its instant, while the app is installed and placed on the ring or an edge, shown or not: a countdown ends by itself, and the operation it names does what the end means (a notification delivery, a note, the next instant written to until, which arms it again), and an instant already past when the app is placed or Gizmate starts runs it once, at once, so a countdown that re-arms itself recovers from a restart across its end (an end that means once should write until to null as it fires, or every start runs it again); onClipboardChange runs once per change of the clipboard while the app is installed and placed on the ring or an edge, shown or not, with the capabilities already approved for it; its operation's inputs named text (the copied text), changeCount (a number), image (the copied picture as a PNG file that lasts the run; retain true keeps it, and its artifact's path is what the state may hold) and file (the copied file, as one record \(GizmoClipboardTrigger.fileShape) naming where the person keeps it, declared as type record and never as a file port, since the file is not copied: a copy made in Finder carries the file beside its name as text, so a gizmo that keeps only text records a video as the word "Screen Recording.mov") are filled when declared, a copy whose text lands up to half a second after its count moved (an app that clears the pasteboard first and writes after) runs with that text, a copy that came and went between two polls still runs, with its changeCount and no text, copies made during a run queue and run in order, Gizmate's own selection reads are not copies, and a copy marked concealed or transient (org.nspasteboard.ConcealedType, as a password manager marks its copies and a sensitive output's clipboard delivery does) is no change at all; none may wait on the user. Runs of one app instance go one at a time, in the order they started, whichever trigger, button or agent started them, so each reads the state the previous one wrote. A run onRefresh, onClipboardChange, onInterval or onTimerEnd starts leaves nothing behind: its outputs go to the state the operation returns and its deliveries, an output a view binds is kept as one artifact, the latest run's, and each such run replaces the records and artifacts of the earlier runs of its operation (a tick a second would otherwise leave 86,400 a day), so a resident shows its latest reading and nothing piles up; an output with retain true keeps every such run instead. A person's press, an agent's gizmos_run and onMount keep every output as an artifact. Declare state.defaultValue (an object), state.version and persistence persistent or session. Python receives the current state and may return a replacement; without a state.schema the default's shape is enforced.
    Sensitive content: a resident that keeps clipboard or screen content (lifecycle onClipboardChange, or an app with state whose input is acquired from the screen) keeps everything the person copies or shows, passwords included; its name or summary must say so with the word "passwords", and staging refuses one that does not. A copy marked concealed never reaches it, and the clipboard acquisition reads a concealed copy as no text.
    Files/images/audio/video values: {path, originalPath?, mediaType?, name?, byteCount?, isDirectory?}; over MCP path may be any readable file, or a folder for a file input. A file that enters a run as an input is copied into Gizmate's storage before the operation sees it and kept beside the run, so a script may keep its path in state: path is that copy, and originalPath is where the person's file is. Read, convert or upload path; reveal, move, rename or tag originalPath (delivery.reveal shows it in Finder, and delivery reveal on an output shows what that output names). A file a gizmo made has only path. A folder is a value of a file input only, and an image, audio or video input refuses one: it enters the run as itself, never copied, with isDirectory true and path and originalPath both the folder, so a script lists and reads its entries there and writes into it or beside it. finderSelection and files hand a selected folder to a file input the same way. An image input takes a file by what it holds, not by its name: a file whose contents are none of \(GizmoImageInputs.formatNames) is refused, naming the input, so a gizmo that takes any file declares type file. Multiple ports take arrays; one value or one artifact into a multiple port becomes a list of one. Collections: [{id, type, value, label?}]. Tables: {columns: [{name, type, label?}], rows: [{id, values: {column: value}}]}. IDs must be stable; values keep their types.
    Inputs are not kept: a run leaves an artifact for each output it produced (a lifecycle run only for an output a view binds, the latest run's), and what it was given is not listed by artifacts_list or shown to other agents, and is not written to disk: the run's record there holds only its size and sha256 (notKept). A file input is the exception, a copy kept beside the run so a script may keep its path. A resident's window shows its state and outputs, never a run's inputs, so a resident keeps exactly what its state and outputs keep. An input port with retain true is also kept as an artifact (outputName input.<name>); declare it only when a view or a later run needs that input itself. An output port with sensitive true is delivered and kept nowhere: declare a password, a token or a key so. It must carry a delivery (clipboard, notes, speak or replace), since that is the only place its value goes; it is never an artifact, never in the run's record or its reply beyond the delivery's byte count, and no view binds it and no state action sets it, both refused at staging.
    Bindings use source input/output/state/item/constant/run. Output bindings carry operation and name; input bindings name the operation's port. path selects object keys or stable item IDs. Constants use value.
    Views: \(kitRule)
    Controls: {id, kind: text|textarea|number|toggle|select|file|drop, label?, binding, options?, config?}; config.placeholder for a text control, config.typedJSON true to edit a non-text value as JSON. Views: {id, component, bindings, actions, controls, children, config}; config.label names a button, and a form's button when the form has one, config.titleKey and config.subtitleKey pick a list or grid row's title and second line, config.emptyText is shown when a list, grid or gallery has nothing. Actions: {id, event, operation, inputs: {port: binding}, stateTarget?, icon?}, using only the events components_list names; any other action drawn as a button (a card's, a form's without config.label, a list, grid, table or gallery item's) reads its id as words, save_city as "Save City", and one with icon, an SF Symbol name (doc.on.doc, trash), is drawn as the kit's icon button instead, bare until hovered with those words in its tooltip, the way Notes draws a row's own actions, so a row's Copy or Delete names one. Forms submit explicitly: a control in a form holds what the person edits until the form's button, which writes the edited state and runs its submit action's operation (a form of state-bound controls with no action shows a button reading Save, or its config.label); a control in a stack or card writes state as the person edits it. A textarea shows up to five lines and scrolls beyond. file/drop controls bind to named input ports and cannot bind to state. List/grid/table/gallery selection supplies the selected item; bind item.id into an operation input for per-item actions. A select action is a button on the item; on a list or a grid the one click action is the card or cell itself, run by a press anywhere on it, so a card that pastes its copy or opens its page declares click and its buttons declare select.
    Workflow: gizmos_stage validates and stages a draft (nothing installs). gizmos_run with gizmoID and draftID previews it for real. gizmos_activate installs the exact draft once its latest preview succeeded: pass its fingerprint, and expectedActiveRevision from gizmos_inspect when the gizmo already exists. workspace_apply places it; a gizmo on no ring slot and no edge is installed but unreachable. gizmos_open shows an installed gizmo where it lives, on the person's screen, for a look; gizmos_close closes what it opened.
    """
}
