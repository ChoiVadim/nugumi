import AppKit
import SwiftUI

// MARK: - Window controller

@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    /// True when the window closed only to make room for a macOS permission
    /// dialog (it will be re-presented by the trust watchers) — distinguishes
    /// that from the user actually finishing or dismissing onboarding.
    private(set) var closedForSystemDialog = false

    private static let contentSize = NSSize(width: 900, height: 640)

    private let model: OnboardingModel
    private let onClose: () -> Void

    init(
        mode: OnboardingModel.Mode,
        onFinished: ((_ skipped: Bool) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        let model = OnboardingModel(mode: mode)
        self.model = model
        self.onClose = onClose
        model.onFinished = onFinished

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Set up Gizmate"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()

        super.init(window: window)
        window.delegate = self

        // Same liquid-glass backdrop as the main window.
        let hosting = NSHostingView(rootView: OnboardingRootView(model: model))
        // Don't let SwiftUI's ideal size drive the window frame — the layout
        // stretches to .infinity, which would balloon the window. The window
        // size is controlled here and SwiftUI fills it.
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        let backdrop = NSVisualEffectView()
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: .darkAqua)
        backdrop.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: backdrop.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
        ])
        window.contentView = backdrop

        model.requestClose = { [weak self] in
            self?.close()
        }
        model.closeBeforeSystemDialog = { [weak self] in
            self?.closedForSystemDialog = true
            self?.window?.orderOut(nil)
            self?.close()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func presentAndActivate() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in self.onClose() }
    }
}
