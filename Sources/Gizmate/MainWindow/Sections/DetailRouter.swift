import SwiftUI

struct DetailRouter: View {
    let section: MainWindowSection

    var body: some View {
        switch section {
        case .home: HomeSection()
        case .ring: RingPage()
        case .edges: EdgesPage()
        case .tools: ToolsPage()
        case .general: GeneralPage()
        case .models: ModelsPage()
        case .providers: ProvidersPage()
        case .shortcuts: ShortcutsPage()
        case .permissions: PermissionsPage()
        case .style: StylePage()
        case .languages: LanguagesPage()
        case .aboutYou: AboutYouPage()
        case .dictionary: DictionaryPage()
        case .snippets: SnippetsPage()
        case .help: HelpSection()
        }
    }
}
