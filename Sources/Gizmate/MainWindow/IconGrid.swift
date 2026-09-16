import SwiftUI

/// Icon picker over every SF Symbol the OS ships. It opens on the curated
/// shortlist because eight thousand glyphs at once is a search problem, not a
/// choice — typing anything searches the whole catalog.
struct IconGrid: View {
    @Binding var selection: String
    var height: CGFloat = 108

    @State private var query = ""
    @State private var limit = IconGrid.pageSize
    /// Held in state, not recomputed in `body`: every cell's `onAppear` reads it,
    /// so a computed property meant re-scanning 8k names a couple hundred times
    /// per page — which is exactly what made typing feel sticky.
    @State private var matches: [String] = ToolIcons.matching("")

    /// Twelve columns, so a page is ten rows — a couple of scrolls' worth.
    private static let pageSize = 120

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 12)

    /// Paged, so a one-letter query doesn't try to lay out thousands of cells.
    /// The last visible cell pulls the next page in, so the whole catalog is
    /// still reachable by scrolling.
    private var results: [String] { Array(matches.prefix(limit)) }

    var body: some View {
        // One container, search bar docked on top of its own grid — two separate
        // rounded boxes read as two text fields next to the name field above.
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FlowTheme.inkTertiary)
                TextField("Search \(ToolIcons.all.count) icons — “download”, “doc”, “heart”", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.ink)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(FlowTheme.inkTertiary)
                    }
                    .plainButton()
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)

            Rectangle().fill(FlowTheme.hairline).frame(height: 1)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(results, id: \.self) { name in
                        let isSelected = name == selection
                        Button { selection = name } label: {
                            Image(systemName: name)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(isSelected ? .white : FlowTheme.inkSecondary)
                                .frame(width: 30, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? FlowTheme.accent : Color.white.opacity(0.05))
                                )
                                .contentShape(Rectangle())
                        }
                        .plainButton()
                        .help(name)
                        // ponytail: last-cell onAppear instead of a scroll-offset
                        // observer — .onScrollTargetVisibilityChange is macOS 15.
                        .onAppear {
                            guard name == results.last, results.count < matches.count else { return }
                            limit += Self.pageSize
                        }
                    }
                }
                .padding(8)
                if results.isEmpty {
                    Text("Nothing matches “\(query)”.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .padding(10)
                }
            }
            .frame(height: height)
        }
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(FlowTheme.subtleFill))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(FlowTheme.hairline, lineWidth: 1))
        .onChange(of: query) { _, newValue in
            matches = ToolIcons.matching(newValue)
            limit = Self.pageSize
        }
    }
}

