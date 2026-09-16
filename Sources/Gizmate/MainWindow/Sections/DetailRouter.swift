import SwiftUI

struct DetailRouter: View {
    let section: MainWindowSection

    var body: some View {
        switch section {
        case .home: HomeSection()
        case .ring: RingSection()
        case .edges: EdgesSection()
        case .general: GeneralPage()
        case .models: ModelsPage()
        case .providers: ProvidersPage()
        case .agents: AgentsPage()
        case .shortcuts: ShortcutsPage()
        case .style: StylePage()
        case .languages: LanguagesPage()
        case .aboutYou: AboutYouPage()
        case .dictionary: DictionaryPage()
        case .snippets: SnippetsPage()
        case .insights: InsightsSection()
        case .help: HelpSection()
        }
    }
}
