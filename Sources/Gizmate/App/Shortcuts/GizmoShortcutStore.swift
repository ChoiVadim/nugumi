import Foundation

/// A key the person recorded for one gizmo, by its folder name. No defaults:
/// a gizmo answers a key only once somebody gives it one. The shipped tools
/// that had a built-in key keep it through `GlobalShortcutAction` instead.
enum GizmoShortcutStore {
    private static let keyPrefix = "com.gizmate.app.gizmoShortcut."

    static func shortcut(for id: String, defaults: UserDefaults = .standard) -> GlobalShortcut? {
        guard let data = defaults.data(forKey: keyPrefix + id),
              let shortcut = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
              shortcut.isValid
        else { return nil }
        return shortcut
    }

    static func set(_ shortcut: GlobalShortcut, for id: String, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        defaults.set(data, forKey: keyPrefix + id)
    }

    static func clear(for id: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: keyPrefix + id)
    }

    static func assignments(ids: [String], defaults: UserDefaults = .standard) -> [String: GlobalShortcut] {
        var found: [String: GlobalShortcut] = [:]
        for id in ids { found[id] = shortcut(for: id, defaults: defaults) }
        return found
    }
}
