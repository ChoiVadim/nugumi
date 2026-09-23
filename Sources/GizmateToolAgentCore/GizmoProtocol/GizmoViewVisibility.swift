import Foundation

/// A view's `when` and `unless`: how one view replaces another in the same
/// panel. A list of chats and the chat it opens are two views over one state
/// key, the list `unless` it holds something and the chat `when` it does, so
/// a row's action that writes the key is the push and an action that writes
/// null is Back. Asked for on 2026-09-23, when tapping an Instagram chat
/// could only open the browser: a panel drew every view it had at once.
extension GizmoViewV2 {
    /// Whether a bound value counts as there: null, false and an empty
    /// string, list or object are nothing, everything else is something.
    public static func holds(_ value: GizmoValueV2?) -> Bool {
        guard let value else { return false }
        if value == .null { return false }
        if let flag = value.boolValue { return flag }
        if let text = value.stringValue { return !text.isEmpty }
        if let list = value.arrayValue { return !list.isEmpty }
        if let object = value.objectValue { return !object.isEmpty }
        return true
    }

    /// Whether the view is drawn, given how its bindings resolve.
    public func isShown(resolving resolve: (GizmoViewBindingV2) -> GizmoValueV2?) -> Bool {
        if let when, !Self.holds(resolve(when)) { return false }
        if let unless, Self.holds(resolve(unless)) { return false }
        return true
    }
}
