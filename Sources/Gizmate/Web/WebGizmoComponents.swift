import AppKit
import UserNotifications

/// The app's own machinery, offered to every gizmo: what the person set up
/// in Settings, the chat and page readers Summarize was built on, and the
/// text cleanups every model answer goes through. The prompts that use them
/// live in the gizmos, where the person can change them.
extension GizmateApp {
    /// Settings as prompt-ready pieces, for the app the person is in.
    func webGizmoContext(front: NSRunningApplication?) -> [String: Any] {
        let category = AppCategoryClassifier.category(for: front?.bundleIdentifier)
        let style = writingStyle(for: category)
        let (results, draft) = (targetLanguage, draftTargetLanguage)
        return [
            "language": ["id": results.id, "name": results.promptName],
            "draftLanguage": ["id": draft.id, "name": draft.promptName],
            "app": ["name": front?.localizedName ?? "", "bundleID": front?.bundleIdentifier ?? "", "category": category.rawValue],
            "style": ["id": style.rawValue, "directive": style.promptDescription(for: draft.id),
                      "resultsDirective": style.promptDescription(for: results.id)],
            "glossary": Voice.glossarySection(for: snippetsStore.usableSnippets(), includeSnippets: true),
            "aboutYou": UserAboutContext.appending(to: ""),
            "notes": NotesContext.appending(to: ""),
        ]
    }

    /// Chat contents leave the Mac only after the person said yes once,
    /// unless the model runs on this Mac. Native, so no gizmo edit removes it.
    func webSummaryConsent(page: Bool) async throws {
        let local = (currentBackend is OllamaClient) && !LLMModel.option(id: textModelID).isCloud
        guard !local, !SummaryConsent.accepted else { return }
        let alert = NSAlert()
        alert.messageText = page ? "Send this page to your AI provider?" : "Send this chat to your AI provider?"
        alert.informativeText = page
            ? "The page contents will be sent to your selected AI provider to generate this summary."
            : "Chat contents — including messages from other people — will be sent to your selected AI provider to generate this summary."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        guard await alert.run() == .alertFirstButtonReturn else { throw CancellationError() }
        SummaryConsent.accepted = true
    }

    /// The open KakaoTalk or Telegram chat since `cutoff`, oldest first.
    func webReadChat(_ app: NSRunningApplication, since cutoff: Date) async throws -> [String: Any] {
        guard let open = ChatArchiveFactory.archive(forFrontmostBundleID: app.bundleIdentifier) else {
            throw WebGizmo.Problem("readChat: \(app.localizedName ?? "this app") is not KakaoTalk or Telegram")
        }
        if app.bundleIdentifier == "com.kakao.KakaoTalkMac" { Task.detached(priority: .utility) { KakaoArchive.prewarmUserId() } }
        let title = focusedWindowTitle(pid: app.processIdentifier)
        // Telegram's window title is the account, so its open chat is read off the screen.
        let ocr = app.bundleIdentifier == TelegramChatDetector.bundleID ? await TelegramChatDetector.openChatTitleCandidates() : []
        let (chat, transcript) = try await Task.detached(priority: .userInitiated) { () throws -> (String, String) in
            let archive = try open()
            let (chat, _) = try archive.chat(forWindowTitle: title, ocrCandidates: ocr)
            let lines = try archive.messages(chatID: chat.id, limit: 3000).filter { $0.date >= cutoff }
            guard !lines.isEmpty else { throw ChatArchiveError.emptyChat }
            return (chat.title, ChatTranscript.format(lines, maxMessages: lines.count, tokenBudget: 12_000))
        }.value
        try await webSummaryConsent(page: false)
        return ["app": app.localizedName ?? "", "chat": chat, "transcript": transcript]
    }

    /// The text of the page open in the browser in front, title first.
    func webReadPage(_ app: NSRunningApplication) async throws -> [String: Any] {
        guard BrowserPageReader.isBrowser(app.bundleIdentifier) else {
            throw WebGizmo.Problem("readPage: \(app.localizedName ?? "this app") is not a browser Gizmate reads")
        }
        let pid = app.processIdentifier
        let title = focusedWindowTitle(pid: pid)
        let page = try await Task.detached(priority: .userInitiated) { try BrowserPageReader.pageTextAndURL(pid: pid) }.value
        try await webSummaryConsent(page: true)
        return ["app": app.localizedName ?? "", "title": title ?? "", "url": page.url ?? "", "text": page.text]
    }

    /// `gizmate.notify` in the packaged app; asks for permission the first time.
    nonisolated static func postGizmoNotification(title: String, body: String, click: (gizmo: String, id: String)? = nil) {
        func show() {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            if let click { content.userInfo = ["gizmo": click.gizmo, "click": click.id] }
            UNUserNotificationCenter.current().delegate = GizmoNotificationClicks.shared
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "gizmate.gizmo.\(UUID().uuidString)",
                                                                       content: content, trigger: nil))
        }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: show()
            case .notDetermined:
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in if granted { show() } }
            default: break
            }
        }
    }
}

/// A click on a gizmo's banner goes back to the page that posted it (`notify(..., {onClick})`).
final class GizmoNotificationClicks: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = GizmoNotificationClicks()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let gizmo = info["gizmo"] as? String, let click = info["click"] as? String {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    WebGizmos.shared.allInstances.filter { $0.gizmo.id == gizmo }.forEach { $0.emit("notify:\(click)", [:]) }
                }
            }
        }
        completionHandler()
    }

    /// Shown while Gizmate is in front too: a gizmo's banner is for now.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
