import AppKit
import Carbon.HIToolbox
import Foundation

/// Plain dictation: mic → realtime STT → each completed phrase is typed into
/// whatever field holds the caret (⌘V paste, like the rewrite/replace flow).
/// A small floating REC pill shows elapsed time; clicking it stops. The
/// user's clipboard is snapshotted once at start and restored after stop.
@MainActor
final class DictationController: NSObject {
    private(set) var isRunning = false

    var onMissingAPIKey: (() -> Void)?
    var onMicrophonePermissionDenied: (() -> Void)?

    private var mic: MicrophoneCapture?
    private var session: RealtimeTranscriptionSession?
    private var pill: NSPanel?
    private var indicator: RecordIndicatorView?
    private var elapsedTimer: Timer?
    private var startedAt: Date?
    private var clipboardSnapshot: PasteboardSnapshot?
    private var lastPasteChangeCount: Int?
    /// Set while a `.dictation` gizmo is waiting on its input: phrases are
    /// collected instead of typed, and handed over when the run ends.
    private var collect: ((String?) -> Void)?
    private var heard: [String] = []
    // Cancellation may arrive off the main actor while permission completes.
    // Mark it immediately, before the main-actor cleanup task can run.
    private final class CancellationFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func cancel() { lock.lock(); defer { lock.unlock() }; value = true }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    private var generation: UUID?
    private var permissionTask: Task<Void, Never>?
    private var recordingCleanup: (@MainActor () -> Void)?

    typealias RecordingStarter = @MainActor (
        String, @escaping @MainActor (String) -> Void, @escaping @MainActor () -> Void
    ) -> (@MainActor () -> Void)

    private let requestAuthorization: @MainActor () async -> Bool
    private let recordingStarter: RecordingStarter?

    init(requestAuthorization: @escaping @MainActor () async -> Bool = { await MicrophoneCapture.requestAuthorization() },
         recordingStarter: RecordingStarter? = nil) {
        self.requestAuthorization = requestAuthorization
        self.recordingStarter = recordingStarter
        super.init()
    }

    func toggle(apiKey: String?) {
        if generation != nil { stop() } else { start(apiKey: apiKey) }
    }

    /// Collects phrases until the user stops. Cancellation also covers a pending
    /// permission prompt, and belongs only to this invocation's generation.
    func dictate(apiKey: String?) async -> String? {
        guard !Task.isCancelled, generation == nil, collect == nil else { return nil }
        let requestID = UUID()
        let cancellation = CancellationFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
                guard !Task.isCancelled else { cont.resume(returning: nil); return }
                heard = []
                collect = { cont.resume(returning: $0) }
                start(apiKey: apiKey, requestID: requestID, cancellation: cancellation)
            }
        } onCancel: {
            cancellation.cancel()
            Task { @MainActor [weak self] in
                self?.finish(requestID: requestID, cancelled: true)
            }
        }
    }

    func start(apiKey: String?) {
        guard generation == nil else { return }
        start(apiKey: apiKey, requestID: UUID())
    }

    private func start(apiKey: String?, requestID: UUID, cancellation: CancellationFlag? = nil) {
        generation = requestID
        guard let apiKey, !apiKey.isEmpty else {
            onMissingAPIKey?()
            finish(requestID: requestID, cancelled: true)
            return
        }
        permissionTask = Task { @MainActor [weak self, requestAuthorization] in
            let authorized = await requestAuthorization()
            guard !Task.isCancelled, cancellation?.isCancelled != true, let self, self.generation == requestID else { return }
            self.permissionTask = nil
            guard authorized else {
                self.onMicrophonePermissionDenied?()
                self.finish(requestID: requestID, cancelled: true)
                return
            }
            self.isRunning = true
            self.clipboardSnapshot = self.collect == nil ? PasteboardSnapshot.capture(from: .general) : nil
            self.lastPasteChangeCount = nil
            let onPhrase: @MainActor (String) -> Void = { [weak self] phrase in
                guard let self, self.generation == requestID else { return }
                self.insert(phrase)
            }
            let onFailure: @MainActor () -> Void = { [weak self] in
                self?.finish(requestID: requestID, cancelled: true)
            }
            if let recordingStarter = self.recordingStarter {
                let cleanup = recordingStarter(apiKey, onPhrase, onFailure)
                // A starter may synchronously fail before returning its cleanup.
                if self.generation == requestID { self.recordingCleanup = cleanup }
                else { cleanup() }
            } else {
                self.startNativeRecording(apiKey: apiKey, requestID: requestID, cancellation: cancellation, onPhrase: onPhrase, onFailure: onFailure)
            }
        }
    }

    private func startNativeRecording(apiKey: String, requestID: UUID, cancellation: CancellationFlag?,
                                      onPhrase: @escaping @MainActor (String) -> Void,
                                      onFailure: @escaping @MainActor () -> Void) {
        let session = RealtimeTranscriptionSession(apiKey: apiKey, safetyIdentifier: Self.safetyIdentifier())
        session.onPhrase = { phrase in Task { @MainActor in onPhrase(phrase) } }
        session.onFailed = { _ in Task { @MainActor in onFailure() } }
        self.session = session
        session.connect()
        guard generation == requestID, cancellation?.isCancelled != true else { return }
        let mic = MicrophoneCapture()
        mic.onPCM = { [weak session] pcm in session?.append(pcm: pcm) }
        mic.onError = { _ in Task { @MainActor in onFailure() } }
        self.mic = mic
        mic.start()
        guard generation == requestID, cancellation?.isCancelled != true else { return }
        showPill()
        startedAt = Date()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == requestID else { return }
                self.tickElapsed()
            }
        }
    }

    func stop() {
        guard let generation else { return }
        finish(requestID: generation, cancelled: false)
    }

    /// Unlike user stop, cancellation discards any partial transcript.
    func cancel() {
        guard let generation else { return }
        finish(requestID: generation, cancelled: true)
    }

    private func finish(requestID: UUID, cancelled: Bool) {
        guard generation == requestID else { return }
        generation = nil
        permissionTask?.cancel()
        permissionTask = nil
        isRunning = false
        let cleanup = recordingCleanup
        recordingCleanup = nil
        cleanup?()
        mic?.stop()
        mic = nil
        session?.close()
        session = nil
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        startedAt = nil
        pill?.orderOut(nil)
        pill = nil
        indicator = nil

        // Give the last ⌘V time to land in the target app, then put the
        // user's clipboard back — unless something else claimed it since.
        if let snapshot = clipboardSnapshot, let lastPaste = lastPasteChangeCount {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if NSPasteboard.general.changeCount == lastPaste {
                    snapshot.restore(to: NSPasteboard.general)
                }
            }
        }
        clipboardSnapshot = nil
        lastPasteChangeCount = nil
        finishCollecting(cancelled: cancelled)
    }

    /// Hands the transcript to whoever called `dictate`. Called from every exit
    /// `start` has as well as from `stop`, because a continuation nobody resumes
    /// is a gizmo that never runs and a ring that never comes back.
    private func finishCollecting(cancelled: Bool) {
        guard let collect else { return }
        self.collect = nil
        let text = heard.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        heard = []
        collect(cancelled || text.isEmpty ? nil : text)
    }

    private func insert(_ phrase: String) {
        guard isRunning else { return }
        let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard collect == nil else { heard.append(text); return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        // ponytail: naive spacing — every phrase gets one trailing space;
        // smart spacing around punctuation if it ever grates.
        pasteboard.setString(text + " ", forType: .string)
        lastPasteChangeCount = pasteboard.changeCount
        KeyboardShortcutPoster.postCommandShortcut(keyCode: CGKeyCode(kVK_ANSI_V))
    }

    private func tickElapsed() {
        guard let startedAt else { return }
        let seconds = Int(Date().timeIntervalSince(startedAt))
        indicator?.setTime(String(format: "%02d:%02d", seconds / 60, seconds % 60))
    }

    /// Same glass pill the live captions collapse into, bottom-right of the
    /// main screen; any click on it stops the dictation.
    private func showPill() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 148, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false

        let root = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        root.autoresizingMask = [.width, .height]
        let glass = GlassHostView(frame: root.bounds, cornerRadius: 20, tintColor: nil, style: .regular)
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass)
        let chrome = GlassChromeOverlayView(frame: root.bounds)
        chrome.cornerRadius = 20
        chrome.autoresizingMask = [.width, .height]
        root.addSubview(chrome)
        panel.contentView = root

        let indicator = RecordIndicatorView(frame: glass.contentView.bounds)
        indicator.autoresizingMask = [.width, .height]
        indicator.onClick = { [weak self] in self?.stop() }
        indicator.onToggleRecord = { [weak self] in self?.stop() }
        glass.contentView.addSubview(indicator)

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let inset: CGFloat = 20
        panel.setFrameOrigin(NSPoint(
            x: visible.maxX - panel.frame.width - inset,
            y: visible.minY + inset + 56   // above the live pill's default spot
        ))
        panel.orderFrontRegardless()
        self.pill = panel
        self.indicator = indicator
        indicator.setTime("00:00")
    }

    /// Same per-install id (and UserDefaults key) the live captions use.
    private static func safetyIdentifier() -> String {
        let key = "liveTranslationSafetyID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let new = UUID().uuidString
        UserDefaults.standard.set(new, forKey: key)
        return new
    }
}
