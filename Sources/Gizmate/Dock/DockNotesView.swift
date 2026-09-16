import SwiftUI

/// Notes, sized for a dock rather than a settings window.
///
/// This is the notes list — there is no page for it in the main window. An
/// edge owns its contents, and a resident tool manages itself beside what it
/// shows, so tags are added, renamed and deleted here, in the chip row.
/// `NotesGrid` and its cards were built for a wide page, and at 360pt they
/// collapse to one column on their own.
///
/// No "all notes" link: the dock holds the whole list already, and a button that
/// only swaps which window you read it in is a row of chrome per panel.
struct DockNotesView: View {
    /// The app's one `NotesStore`, handed in rather than reached for through
    /// `GizmateSettingsBridge`: that bridge belongs to the main window and dies
    /// with it, and a dock outlives the main window by design.
    @ObservedObject var notes: NotesStore

    /// `nil` is All. Holding the tag's id rather than an index keeps the
    /// selection pointing at the same tag when tags are added or removed. Kept
    /// in defaults so the folder open here is the folder open after a relaunch.
    @AppStorage(NotesStore.selectedTagKey) private var selectedTagRaw = ""
    private var selectedTagID: UUID? {
        get { UUID(uuidString: selectedTagRaw).flatMap { notes.tag($0)?.id } }
        nonmutating set { selectedTagRaw = newValue?.uuidString ?? "" }
    }
    /// Handed to `NotesGrid` so a just-added note opens with the caret in it.
    @State private var focusedNoteID: UUID?
    /// Open when a tag is being added or renamed. `nil` is the normal state.
    @State private var tagEditor: TagEditorMode?

    enum TagEditorMode: Hashable {
        case adding
        case renaming(UUID)
    }

    private var tags: [NoteTag] { notes.tags }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider().background(FlowTheme.hairline)
            if let tagEditor {
                TagEditorRow(
                    initialName: name(for: tagEditor),
                    initialSymbol: symbol(for: tagEditor),
                    onSave: { save(tagEditor, named: $0, symbol: $1) },
                    onDelete: deleteAction(for: tagEditor),
                    onCancel: { self.tagEditor = nil }
                )
                // Fresh identity per mode, so renaming a second tag does not
                // reuse the first one's draft.
                .id(tagEditor)
            }
            noteList
        }
        // No padding of its own: the panel holds every resident off the glass
        // by `DockGeometry.contentMargin`, so one here would be doubled.
        .foregroundStyle(FlowTheme.ink)
    }

    // MARK: - Tags

    /// Tag chips, then the + that adds a note. No composer: the card is already
    /// an editor, so a separate box to type into before the card exists is a
    /// second way to write the same note, one of them without the tag picker
    /// or tick.
    private var header: some View {
        HStack(spacing: 8) {
            tagChips
            Spacer(minLength: 0)
            // No hover label: it is drawn beside the disc and would land on the
            // chips. The panel is 360pt wide, not a page header with room.
            ResetDiscButton(symbol: "plus", label: "", accessibilityTitle: "Add note") {
                tagEditor = nil
                focusedNoteID = notes.add(tagID: selectedTagID).id
            }
        }
    }

    /// All, one chip per tag, then a `+` that makes one. Double-clicking a tag
    /// renames it — the gesture the page used, kept because a chip has no room
    /// for a second control.
    private var tagChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(symbol: "tray.full", title: "All", id: nil)
                ForEach(tags) { tag in
                    chip(symbol: tag.ringSymbol, title: tag.name, id: tag.id,
                         onRename: { tagEditor = .renaming(tag.id) })
                }
                newTagChip
            }
            .padding(.horizontal, 1)
        }
        .frame(height: 24)
    }

    /// Not a Button: a Button next to a rival count-2 gesture doesn't fire
    /// until the double-click interval has run out — a visible stall on every
    /// tag switch. `onClick` reads the click count off the event instead.
    private func chip(symbol: String, title: String, id: UUID?, onRename: (() -> Void)? = nil) -> some View {
        let selected = selectedTagID == id
        return HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9))
            Text(title).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(selected ? FlowTheme.ink : FlowTheme.inkSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(selected ? FlowTheme.raised : FlowTheme.subtleFill))
        .contentShape(Capsule())
        .onClick({ selectedTagID = id }, double: onRename)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions {
            if let onRename { Button("Rename tag", action: onRename) }
        }
    }

    /// The same capsule as a tag, holding only a `+`: it sits in the row of
    /// things it adds to, which is what says what it adds.
    private var newTagChip: some View {
        Button {
            tagEditor = .adding
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(FlowTheme.inkTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(FlowTheme.subtleFill))
                .contentShape(Capsule())
        }
        .plainButton()
        .help("New tag")
        .accessibilityLabel("New tag")
    }

    // MARK: - List

    /// The real note cards, not a stripped-down list. `NotesGrid` lays out with
    /// `.adaptive(minimum: 235)`, so at a dock panel's width it already collapses
    /// to a single column — one card per row, with no second implementation to
    /// keep in step.
    /// `OverlayScrollHost` rather than a SwiftUI `ScrollView`: this is a
    /// borderless panel, where AppKit reverts a set-by-property overlay scroller
    /// back to the wide legacy one. See its doc comment.
    private var noteList: some View {
        OverlayScrollHost {
            // `cardHeight: nil` — one card per row here, so a fixed height only
            // buys dead space under a two-word note.
            NotesGrid(
                store: notes,
                tagID: selectedTagID,
                focusedNoteID: $focusedNoteID,
                cardHeight: nil
            )
            // Clear of the overlay scroller, which floats over the content.
            .padding(.trailing, 4)
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Tag editing

    private func name(for mode: TagEditorMode) -> String {
        switch mode {
        case .adding: return ""
        case .renaming(let id): return notes.tag(id)?.name ?? ""
        }
    }

    /// Empty means "no icon of its own" — the ring falls back to a plain tag
    /// glyph rather than the tag's name.
    private func symbol(for mode: TagEditorMode) -> String {
        switch mode {
        case .adding: return ""
        case .renaming(let id): return notes.tag(id)?.symbol ?? ""
        }
    }

    /// Nil while adding: there is nothing to delete yet.
    private func deleteAction(for mode: TagEditorMode) -> (() -> Void)? {
        guard case .renaming(let id) = mode else { return nil }
        return {
            // The notes survive and fall back to untagged — see
            // `NotesStore.deleteTag`.
            notes.deleteTag(id)
            selectedTagID = nil
            tagEditor = nil
        }
    }

    private func save(_ mode: TagEditorMode, named name: String, symbol: String) {
        let symbol: String? = symbol.isEmpty ? nil : symbol
        switch mode {
        case .adding:
            selectedTagID = notes.addTag(named: name, symbol: symbol).id
        case .renaming(let id):
            notes.updateTag(id, name: name, symbol: symbol)
        }
        tagEditor = nil
    }
}
