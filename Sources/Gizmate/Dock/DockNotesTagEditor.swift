import SwiftUI

/// One text field for adding or renaming a tag, in the notes edge panel. It was
/// the Notes page's and moved here when that page went: an edge owns its
/// contents, and a resident tool manages its own tags beside the tags, the
/// same way the folder hub manages folders beside the folders.
///
/// Same draft-then-commit contract as the note editor: nothing reaches the
/// store until Save, Esc cancels.
struct TagEditorRow: View {
    /// Name and icon, committed together.
    let onSave: (String, String) -> Void
    /// Nil while adding a tag — there is nothing to delete yet.
    let onDelete: (() -> Void)?
    let onCancel: () -> Void

    @State private var name: String
    @State private var symbol: String
    @State private var hoveringDelete = false
    @FocusState private var focused: Bool

    init(
        initialName: String,
        initialSymbol: String = "",
        onSave: @escaping (String, String) -> Void,
        onDelete: (() -> Void)? = nil,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        _name = State(initialValue: initialName)
        _symbol = State(initialValue: initialSymbol)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SubCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(onDelete == nil ? "New tag" : "Rename tag")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .textCase(.uppercase)
                        .kerning(0.6)
                    Spacer(minLength: 8)
                    // Up here rather than beside Save: a rare, destructive
                    // action, kept quiet and far from the button the hand goes
                    // to after Return. A filled red pill outshouted Save.
                    if let onDelete {
                        Button(action: onDelete) {
                            Text("Delete tag")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(
                                    Color(red: 1.0, green: 0.62, blue: 0.62)
                                        .opacity(hoveringDelete ? 1 : 0.7)
                                )
                                .contentShape(Rectangle())
                        }
                        .plainButton()
                        .onHover { hoveringDelete = $0 }
                    }
                }

                HStack(spacing: 10) {
                    // Sized to what it holds. A tag name is a word, and a
                    // full-width slab promises a paragraph.
                    TextField("Tag name", text: $name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .frame(width: 220)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.white.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(
                                    focused ? FlowTheme.accent.opacity(0.55) : FlowTheme.hairline,
                                    lineWidth: 1
                                )
                        )
                        .focused($focused)
                        .onSubmit { commit() }

                    SecondaryButton(title: "Save", action: commit)
                        .disabled(trimmed.isEmpty)
                        .opacity(trimmed.isEmpty ? 0.45 : 1)
                    RowIconButton(symbol: "xmark", action: onCancel)
                    Spacer(minLength: 0)
                }

                // This is what the ring shows for the tag — the orbit draws the
                // icon, never the name, so it is worth picking one.
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ring icon")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FlowTheme.inkSecondary)
                    IconGrid(selection: $symbol, height: 108)
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: focused)
        .onAppear { focused = true }
        .onExitCommand { onCancel() }
    }

    private func commit() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed, symbol)
    }
}
