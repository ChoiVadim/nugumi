import AppKit

/// `gizmate.media`: what Music or Spotify is playing (from the notifications
/// both post on every change, and their scripting dictionaries), and
/// play/pause/next/previous for whatever is playing, through the media keys.
enum MediaComponent: WebGizmoComponent {
    static let namespace = "media"

    static let js = """
        media: {
          nowPlaying: () => post('media.nowPlaying'),
          command: (command) => post('media.command', { command }),
          on: (fn) => sub('media', fn),
        },
    """

    static let docs = """
    // Music and media
    media.nowPlaying(): Promise<{app, title, artist, album, duration, position, playing, artwork?} | null>   // Music or Spotify; artwork: a path or URL
    media.command('playpause' | 'next' | 'previous' | 'forward' | 'rewind')   // the media keys: reaches whatever is playing, browsers too
    media.on((track) => void)                     // Music or Spotify changed track or started/stopped: {app, title, artist, album, playing}
    """

    private static var listening = false

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        listen()
        switch call.name {
        case "nowPlaying":
            return await Task.detached { nowPlaying() }.value ?? NSNull()
        case "command":
            let keys: [String: Int32] = ["playpause": 16, "next": 17, "previous": 18, "forward": 19, "rewind": 20]
            guard let key = keys[call.string("command")] else { throw WebGizmo.Problem("media.command: playpause, next, previous, forward or rewind") }
            guard call.acts("press the \(call.string("command")) media key") else { return true }
            for down in [true, false] {
                let flags = down ? 0xa00 : 0xb00
                NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                                   timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | flags, data2: -1)?
                    .cgEvent?.post(tap: .cghidEventTap)
            }
            return true
        default:
            throw call.unknown()
        }
    }

    private static func listen() {
        guard !listening else { return }
        listening = true
        let center = DistributedNotificationCenter.default()
        for (name, app) in [("com.apple.Music.playerInfo", "Music"), ("com.spotify.client.PlaybackStateChanged", "Spotify")] {
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
                let info = note.userInfo ?? [:]
                let event: [String: Any] = ["app": app, "title": info["Name"] as? String ?? "", "artist": info["Artist"] as? String ?? "",
                                            "album": info["Album"] as? String ?? "", "playing": info["Player State"] as? String == "Playing"]
                MainActor.assumeIsolated { WebGizmos.shared.broadcast("media", event) }
            }
        }
    }

    /// Asks only a player that is already running, so asking never launches one.
    nonisolated private static func nowPlaying() -> [String: Any]? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        for (bundleID, app) in [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")] where running.contains(bundleID) {
            let art = app == "Spotify" ? "artwork url of current track" : "\"\""
            let source = """
            tell application id "\(bundleID)"
              if player state is stopped then return {}
              return {name of current track, artist of current track, album of current track, duration of current track, player position, (player state is playing), \(art)}
            end tell
            """
            var error: NSDictionary?
            guard let reply = NSAppleScript(source: source)?.executeAndReturnError(&error), reply.numberOfItems >= 6 else { continue }
            func text(_ index: Int) -> String { reply.atIndex(index)?.stringValue ?? "" }
            // Spotify reports milliseconds, Music seconds.
            let duration = (reply.atIndex(4)?.doubleValue ?? 0) / (app == "Spotify" ? 1000 : 1)
            var out: [String: Any] = ["app": app, "title": text(1), "artist": text(2), "album": text(3), "duration": duration,
                                      "position": reply.atIndex(5)?.doubleValue ?? 0, "playing": reply.atIndex(6)?.booleanValue ?? false]
            if app == "Spotify", !text(7).isEmpty { out["artwork"] = text(7) }
            if app == "Music", let artwork = musicArtwork() { out["artwork"] = artwork }
            return out
        }
        return nil
    }

    nonisolated private static func musicArtwork() -> String? {
        var error: NSDictionary?
        guard let data = NSAppleScript(source: "tell application id \"com.apple.Music\" to return raw data of artwork 1 of current track")?
            .executeAndReturnError(&error).data, !data.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "gizmate-artwork.png")
        return (try? data.write(to: url)) != nil ? url.path : nil
    }
}
