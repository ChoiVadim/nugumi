import Foundation

/// `gizmate.live`: Live's realtime translation with no window of its own. The
/// OpenAI session, the microphone or system-audio capture and the transcript
/// model are the ones Live always used; the page draws what it hears.
@MainActor
final class WebLiveSession {
    private var session: RealtimeTranslationSession?
    private var mic: MicrophoneCapture?
    private var system: SystemAudioCapture?
    private var dialogue = LiveDialogue()
    private var language: TranslationLanguage
    private var source: LiveAudioSource
    private var generation = 0
    private var startedAt: Date?
    private var seconds: TimeInterval = 0
    private var status = "stopped"
    private var pendingEmit = false
    private let apiKey: String
    private let emit: ([String: Any]) -> Void

    init(apiKey: String, language: TranslationLanguage, source: LiveAudioSource, emit: @escaping ([String: Any]) -> Void) {
        self.apiKey = apiKey
        self.language = language
        self.source = source
        self.emit = emit
    }

    func start() {
        dialogue = LiveDialogue()
        seconds = 0
        connect()
    }

    func pause() {
        guard session != nil else { return }
        teardown()
        update("paused")
    }

    func resume() {
        guard session == nil, status == "paused" else { return }
        connect()
    }

    func stop() {
        teardown()
        update("stopped")
    }

    func setSource(_ next: LiveAudioSource) {
        source = next
        guard let session else { return }
        generation += 1
        mic?.stop(); mic = nil
        system?.stop(); system = nil
        capture(into: session, generation: generation)
        send()
    }

    func setLanguage(_ next: TranslationLanguage) {
        language = next
        session?.setLanguage(LiveTranslationLanguage.apiCode(for: next))
        send()
    }

    private func connect() {
        generation += 1
        startedAt = Date()
        let session = RealtimeTranslationSession(apiKey: apiKey, languageCode: LiveTranslationLanguage.apiCode(for: language),
                                                 safetyIdentifier: Self.safetyIdentifier())
        session.onTranslatedDelta = { [weak self] delta, ms in self?.dialogue.appendTranslation(delta, ms: ms); self?.send() }
        session.onSourceDelta = { [weak self] delta, ms in self?.dialogue.appendOriginal(delta, ms: ms); self?.send() }
        session.onServerError = { [weak self] message in self?.update(self?.status ?? "listening", message: message) }
        session.onStatusChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case .connecting: self.update("connecting")
            case .listening: self.update("listening")
            case .reconnecting: self.update("reconnecting")
            case .failed(let message): self.teardown(); self.update("failed", message: message)
            case .closed: break
            }
        }
        self.session = session
        session.connect()
        update("connecting")
        capture(into: session, generation: generation)
    }

    /// OpenAI's per-install safety identifier, the same one Live always sent.
    static func safetyIdentifier() -> String {
        let key = "liveTranslationSafetyID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let new = UUID().uuidString
        UserDefaults.standard.set(new, forKey: key)
        return new
    }

    private func capture(into session: RealtimeTranslationSession, generation: Int) {
        switch source {
        case .systemAudio:
            let capture = SystemAudioCapture()
            capture.onPCM = { [weak session] data in session?.append(pcm: data) }
            capture.onError = { [weak self] message in self?.update(self?.status ?? "listening", message: message) }
            system = capture
            Task { await capture.start() }
        case .microphone:
            Task { [weak self] in
                guard await MicrophoneCapture.requestAuthorization() else {
                    self?.teardown(); self?.update("failed", message: "Microphone access is needed. Allow it in System Settings › Privacy & Security › Microphone.")
                    return
                }
                guard let self, self.generation == generation, self.session != nil else { return }
                let mic = MicrophoneCapture()
                mic.onPCM = { [weak session] data in session?.append(pcm: data) }
                mic.onError = { [weak self] message in self?.update(self?.status ?? "listening", message: message) }
                mic.start()
                self.mic = mic
            }
        }
    }

    private func teardown() {
        if let startedAt { seconds += Date().timeIntervalSince(startedAt) }
        startedAt = nil
        generation += 1
        session?.onStatusChange = nil
        mic?.stop(); mic = nil
        system?.stop(); system = nil
        session?.close(); session = nil
    }

    private func update(_ next: String, message: String? = nil) {
        status = next
        send(message: message)
    }

    /// At most ten a second: the realtime model sends a delta per word.
    private func send(message: String? = nil) {
        if message == nil, pendingEmit { return }
        pendingEmit = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (message == nil ? 0.1 : 0)) { [weak self] in
            guard let self else { return }
            self.pendingEmit = false
            let active = self.startedAt.map { Date().timeIntervalSince($0) } ?? 0
            var event: [String: Any] = [
                "status": self.status, "source": self.source == .systemAudio ? "system" : "microphone",
                "language": ["id": self.language.id, "name": self.language.displayName],
                "seconds": Int(self.seconds + active),
                "rows": self.dialogue.rows.map { ["source": $0.source, "translation": $0.translation] },
                "translation": self.dialogue.translationText,
            ]
            if let message { event["message"] = message }
            self.emit(event)
        }
    }
}
