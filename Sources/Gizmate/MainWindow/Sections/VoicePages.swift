import SwiftUI

// MARK: - Voice pages
//
// How Gizmate sounds: register, languages, background about you, and the
// words it reuses. One page per sidebar row; the bodies are the tabs these
// pages replaced, unchanged.

struct StylePage: View {
    var body: some View {
        DetailContainer("Style", subtitle: "How Gizmate sounds when it writes for you.") {
            StyleTab()
        }
    }
}

struct LanguagesPage: View {
    var body: some View {
        DetailContainer("Languages", subtitle: "The languages Gizmate reads into and writes in.") {
            LanguagesTab()
        }
    }
}

struct AboutYouPage: View {
    var body: some View {
        DetailContainer("About you", subtitle: "A few lines about you that every answer is written with.") {
            AboutYouTab()
        }
    }
}

/// Words and names kept exactly as written. `isAddingNew` is owned by the page
/// because the "Add" disc that flips it lives in the page header, not in the
/// list. Leaving the page tears the view down, which abandons a half-written
/// entry the same way switching tabs used to.
struct DictionaryPage: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    @State private var isAddingNew = false

    var body: some View {
        DetailContainer(
            "Dictionary",
            subtitle: "Words and names Gizmate keeps exactly as written.",
            accessory: ResetDiscButton(symbol: "plus", label: "Add word", accessibilityTitle: "Add word") {
                isAddingNew = true
            }
        ) {
            SnippetsList(store: bridge.snippets, kind: .dictionaryTerm, isAddingNew: $isAddingNew)
        }
    }
}

/// Short phrases expanded before rewriting. Same shape as `DictionaryPage`
/// over the other `SnippetKind`.
struct SnippetsPage: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    @State private var isAddingNew = false

    var body: some View {
        DetailContainer(
            "Snippets",
            subtitle: "Short phrases Gizmate expands before rewriting.",
            accessory: ResetDiscButton(symbol: "plus", label: "Add snippet", accessibilityTitle: "Add snippet") {
                isAddingNew = true
            }
        ) {
            SnippetsList(store: bridge.snippets, kind: .snippet, isAddingNew: $isAddingNew)
        }
    }
}

// MARK: - Style

struct StyleTab: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        Group {
            ForEach(AppCategory.allCases, id: \.self) { category in
                StyleCard(category: category, selection: bridge.writingStyleBinding(category))
            }
        }
    }
}

// MARK: - About you

/// Free-text background about the user, appended to every prompt so answers
/// pick the meaning most relevant to them (e.g. "RLS" → Row-Level Security for
/// a developer). Written straight to UserDefaults — prompts read it at request
/// time, so no bridge state is involved.
struct AboutYouTab: View {
    @State private var draft = UserAboutContext.text

    var body: some View {
        Group {
            SubCard {
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Who you are")
                            .font(FlowTheme.serif(19))
                            .foregroundStyle(FlowTheme.ink)

                        Text("A couple of sentences is plenty. Worth mentioning:")
                            .font(.system(size: 12.5))
                            .foregroundStyle(FlowTheme.inkTertiary)
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: 12) {
                            hintRow("briefcase", "What you do - \"iOS developer\", \"nurse\", \"law student\".")
                            hintRow("wrench.and.screwdriver", "Tools and topics you live in - PostgreSQL, Figma, crypto.")
                            hintRow("sparkles", "Anything that shapes what you read and write every day.")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Rectangle()
                        .fill(FlowTheme.hairline)
                        .frame(width: 1)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Background")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(FlowTheme.inkSecondary)

                        PlainTextEditor(text: $draft)
                            .frame(minHeight: 150, maxHeight: 280)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 12)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(FlowTheme.hairline, lineWidth: 1))
                            .overlay(alignment: .topLeading) {
                                if draft.isEmpty {
                                    Text("I'm a software developer at a fintech startup.\nI work with PostgreSQL, Swift, and TypeScript.\nOutside work I follow F1 and read about space.")
                                        .font(.system(size: 13))
                                        .foregroundStyle(FlowTheme.inkTertiary.opacity(0.55))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.vertical, 9)
                                        .padding(.horizontal, 12)
                                        .allowsHitTesting(false)
                                }
                            }
                            .onChange(of: draft) { _, newValue in
                                UserAboutContext.text = newValue
                            }

                        Text("\(draft.count) / \(UserAboutContext.maxLength)")
                            .font(.system(size: 11))
                            .foregroundStyle(draft.count > UserAboutContext.maxLength ? Color(red: 1.0, green: 0.62, blue: 0.62) : FlowTheme.inkTertiary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func hintRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(FlowTheme.accent)
                .frame(width: 16)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(FlowTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
