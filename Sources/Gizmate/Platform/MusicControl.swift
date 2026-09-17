import AppKit
import GizmateToolAgentCore

/// `music.control`: play, pause, skip, or ask what is playing, in Music or
/// Spotify.
///
/// Both publish a scripting dictionary with these exact verbs, which is why
/// this is in the catalog and clicking a menu item by title is not: `play`
/// and `player state` are what the application promises, in every language
/// and every version, while "Playback ▸ Play" is a string that moves.
enum MusicApp: String, CaseIterable, Sendable {
    case music, spotify

    static let names = allCases.map(\.rawValue).joined(separator: ", ")

    /// The name AppleScript addresses it by, which is also what the person
    /// sees, and the bundle id the running and installed checks use.
    var scriptName: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        }
    }

    var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        }
    }
}

enum MusicAction: String, CaseIterable, Sendable {
    case play, pause, playPause, next, previous, status

    static let names = allCases.map(\.rawValue).joined(separator: ", ")

    /// The dictionary verb, or none for a question.
    var verb: String? {
        switch self {
        case .play: "play"
        case .pause: "pause"
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        case .status: nil
        }
    }

    /// What the reply says it did, for the line the Ring shows.
    var past: String {
        switch self {
        case .play: "Playing"
        case .pause: "Paused"
        case .playPause: "Toggled"
        case .next: "Skipped to the next track in"
        case .previous: "Went back a track in"
        case .status: "Playing"
        }
    }
}

/// What one run learned: the player's state and, when there is one, the track.
struct MusicReading: Equatable, Sendable {
    /// `playing`, `paused`, `stopped`, or `notrunning` when the application
    /// is closed and nothing asked it to open.
    let state: String
    let track: String
    let artist: String

    var isPlaying: Bool { state == "playing" }
    var isRunning: Bool { state != "notrunning" }

    /// Three fields, tab-free and newline-free by construction, so one line
    /// comes back rather than a descriptor to unpack.
    static func parse(_ text: String) -> MusicReading {
        let parts = text.components(separatedBy: "|")
        return .init(state: parts.first ?? "stopped",
                     track: parts.count > 1 ? parts[1] : "",
                     artist: parts.count > 2 ? parts[2] : "")
    }
}

enum MusicControl {
    static let capability = "music.control"

    /// Guarded on `is running`, which is the one question an application
    /// answers without being launched to answer it: a `tell` that reaches a
    /// closed Music opens Music, and "pause my music" must never start
    /// playing something.
    static func script(_ action: MusicAction, in app: MusicApp) -> String {
        let name = app.scriptName
        let verb = action.verb.map { "    \($0)\n" } ?? ""
        return """
        if application "\(name)" is not running then return "notrunning||"
        tell application "\(name)"
        \(verb)    set s to player state as text
            try
                return s & "|" & (name of current track) & "|" & (artist of current track)
            on error
                return s & "||"
            end try
        end tell
        """
    }

    /// Which player a run without an app input means: the one that is
    /// running, the one that is playing when both are, and none when neither
    /// is. Reading a closed player's state would open it, so a player that is
    /// not running is never asked anything.
    @MainActor
    static func target(_ read: (MusicApp) throws -> MusicReading) rethrows -> MusicApp? {
        let running = MusicApp.allCases.filter { AppleEventBroker.isRunning(bundleID: $0.bundleID) }
        guard running.count > 1 else { return running.first }
        for app in running where try read(app).isPlaying { return app }
        return running.first
    }

    /// Why this copy cannot serve it: neither player is on the Mac.
    static func unavailableReason() -> String? {
        MusicApp.allCases.contains(where: { AppleEventBroker.isInstalled(bundleID: $0.bundleID) })
            ? nil
            : "neither Music nor Spotify is installed on this Mac."
    }

    @MainActor
    static func read(_ action: MusicAction, in app: MusicApp) throws -> MusicReading {
        let descriptor = try AppleEventBroker.run(script(action, in: app),
                                                  subject: "\(app.scriptName) was not controlled",
                                                  target: app.scriptName)
        return .parse(descriptor.stringValue ?? "stopped||")
    }
}

extension GizmoNativeExecutors {
    /// `music.control`: the action input says what to do, the optional app
    /// input says where. `read` performs it and answers what the player shows
    /// afterwards, so the line is what happened rather than what was asked.
    static func controlMusic(_ context: GizmoExecutionContext,
                             read: (MusicAction, MusicApp) throws -> MusicReading,
                             target: () throws -> MusicApp?) throws -> GizmoExecutionResult {
        guard let name = context.inputs["action"]?.stringValue else { throw GizmoPlatformError.missingInput("action") }
        guard let action = MusicAction(rawValue: name) else {
            throw GizmoPlatformError.execution("action \"\(name)\" is not one it can do: the actions are \(MusicAction.names).")
        }
        let app: MusicApp?
        if let wanted = context.inputs["app"]?.stringValue, !wanted.isEmpty {
            guard let named = MusicApp(rawValue: wanted) else {
                throw GizmoPlatformError.execution("app \"\(wanted)\" is not a player it knows: the players are \(MusicApp.names).")
            }
            app = named
        } else {
            app = try target()
        }
        guard let app else {
            throw GizmoPlatformError.execution("Neither Music nor Spotify is running, and starting one to \(action.rawValue) would begin playing something nobody asked for. Open the player first, or pass app to say which one.")
        }
        let reading = try read(action, app)
        guard reading.isRunning else {
            throw GizmoPlatformError.execution("\(app.scriptName) is not running, so there is nothing to \(action.rawValue).")
        }
        let song = reading.track.isEmpty ? "" : " \(reading.track)" + (reading.artist.isEmpty ? "" : " by \(reading.artist)")
        let text: String
        switch reading.state {
        case "playing": text = "\(action.past)\(song.isEmpty ? " in " + app.scriptName : song + " in " + app.scriptName)."
        case "paused": text = song.isEmpty ? "\(app.scriptName) is paused." : "Paused\(song) in \(app.scriptName)."
        default: text = "\(app.scriptName) is not playing anything."
        }
        var outputs: [String: GizmoValueV2] = [:]
        if context.operation.output(named: "text") != nil { outputs["text"] = .string(text) }
        if context.operation.output(named: "playing") != nil { outputs["playing"] = .bool(reading.isPlaying) }
        if context.operation.output(named: "track") != nil { outputs["track"] = .string(reading.track) }
        if context.operation.output(named: "artist") != nil { outputs["artist"] = .string(reading.artist) }
        return .init(outputs: outputs, logs: text,
                     receipt: ["app": .string(app.rawValue), "state": .string(reading.state),
                               "track": .string(reading.track), "artist": .string(reading.artist)])
    }
}
