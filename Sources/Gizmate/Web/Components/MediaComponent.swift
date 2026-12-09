import AppKit

/// `gizmate.media`: what the Mac is playing (the system's Now Playing, so a
/// browser video too; Music and Spotify's notifications and dictionaries), and
/// play/pause/next/previous for whatever is playing, through the media keys.
enum MediaComponent: WebGizmoComponent {
    static let namespace = "media"

    static let js = """
        media: {
          nowPlaying: () => post('media.nowPlaying'),
          command: (command, options = {}) => post('media.command', { command, ...options }),
          on: (fn) => sub('media', fn),
        },
    """

    static let docs = """
    // Music and media
    media.nowPlaying(): Promise<{app, title, artist, album, duration, position, playing, artwork?} | null>   // whatever plays: a browser video, Music, Spotify; artwork: a path or URL
    media.command('playpause' | 'next' | 'previous' | 'forward' | 'rewind')   // the media keys: reaches whatever is playing, browsers too
    media.command('play' | 'pause', {app?: 'Music' | 'Spotify'}?)   // exactly that, never a toggle: pause stops every one running,
        // play needs app when both run; other players (a browser) have only playpause
    media.on((track) => void)                     // Music or Spotify changed track or started/stopped: {app, title, artist, album, playing}
        // other players post nothing: read nowPlaying() again every few seconds while shown
    """

    private static var listening = false

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        listen()
        switch call.name {
        case "nowPlaying":
            if let system = await systemNowPlaying() { return system }
            return await Task.detached { nowPlaying() }.value ?? NSNull()
        case "command" where ["play", "pause"].contains(call.string("command")):
            let command = call.string("command"), wanted = (call.args["app"] as? String)?.lowercased()
            let running = [("com.spotify.client", "spotify"), ("com.apple.Music", "music")].filter { player in
                !NSRunningApplication.runningApplications(withBundleIdentifier: player.0).isEmpty && (wanted == nil || wanted == player.1)
            }
            guard !running.isEmpty else {
                let which = wanted.map { "\($0) is not running" } ?? "neither is running"
                throw WebGizmo.Problem("media.command: \(command) reaches Music or Spotify, and \(which); other players have only playpause")
            }
            if command == "play", running.count > 1 { throw WebGizmo.Problem("media.command: Music and Spotify both run; say which with {app}") }
            guard call.acts("\(command) \(running.map(\.1).joined(separator: " and "))") else { return true }
            for player in running {
                var error: NSDictionary?
                NSAppleScript(source: "tell application id \"\(player.0)\" to \(command)")?.executeAndReturnError(&error)
                if let error { throw WebGizmo.Problem("media.command: \(player.1) said \(error[NSAppleScript.errorMessage] ?? error)") }
            }
            return true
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

    /// The system's Now Playing, which sees every player, a browser video too. MediaRemote answers only
    /// Apple-signed processes since macOS 15.4, so osascript reads it. Music and Spotify are asked themselves,
    /// for their covers; so is everything when osascript cannot answer.
    private static func systemNowPlaying() async -> Any? {
        let result = await WebGizmoBridge.exec("osascript -l JavaScript -e \"$1\"", args: [mediaRemote],
                                               cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 5)
        guard result["code"] as? Int == 0, let out = (result["stdout"] as? String)?.data(using: .utf8),
              let reply = try? JSONSerialization.jsonObject(with: out, options: .fragmentsAllowed) else { return nil }
        guard var track = reply as? [String: Any] else { return NSNull() }
        if ["com.apple.Music", "com.spotify.client"].contains(track.removeValue(forKey: "bundle") as? String) { return nil }
        return track
    }

    // ponytail: no cover for other players. The artwork comes only through a completion block, which JXA
    // cannot hand MediaRemote; a helper dylib loaded by /usr/bin/perl (ungive/mediaremote-adapter) can.
    private static let mediaRemote = """
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
    const R = $.NSClassFromString('MRNowPlayingRequest'), info = R.localNowPlayingItem.nowPlayingInfo;
    const v = (k) => { const o = info.valueForKey('kMRMediaRemoteNowPlayingInfo' + k); return o && !o.isNil() ? ObjC.unwrap(o) : undefined };
    if (!info || info.isNil()) 'null'; else {
      // ElapsedTime is as of Timestamp, and has moved on at PlaybackRate since.
      const rate = v('PlaybackRate') || 0, stamp = v('Timestamp'), client = R.localNowPlayingPlayerPath.client;
      let position = v('ElapsedTime') || 0;
      if (rate && stamp instanceof Date) position += (Date.now() - stamp.getTime()) / 1000 * rate;
      JSON.stringify({ app: ObjC.unwrap(client.displayName) || '', bundle: ObjC.unwrap(client.bundleIdentifier) || '',
        title: v('Title') || '', artist: v('Artist') || '', album: v('Album') || '', duration: v('Duration') || 0, position,
        playing: !!ObjC.unwrap(R.localIsPlaying) });
    }
    """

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
