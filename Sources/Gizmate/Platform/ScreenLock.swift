import CoreGraphics
import Foundation

/// Whether the person can see the screen. On a locked Mac the front
/// application is loginwindow (the screen saver while it runs), and
/// window.place moved its window there (tester1 round 14 N4): an action
/// on the person's window or appearance while nobody is looking is
/// refused, so an agent previewing on a locked Mac hears why instead of
/// moving what it did not mean to.
enum ScreenLock {
    /// `CGSessionCopyCurrentDictionary`'s key: 1 while the screen is
    /// locked, absent otherwise.
    static let sessionKey = "CGSSessionScreenIsLocked"

    /// What is in front while the screen is locked or the saver runs.
    static let lockedFrontBundles: Set<String> = ["com.apple.loginwindow", "com.apple.ScreenSaver.Engine"]
    static let lockedFrontNames: Set<String> = ["loginwindow", "ScreenSaverEngine"]

    static let placeRefusal = "The screen is locked; nothing to place. Unlock it and run it again."
    static let appearanceRefusal = "The screen is locked; nothing to switch. Unlock it and run it again."
    static let activateRefusal = "The screen is locked, so nothing can be brought to the front. Unlock it and run it again."

    /// Whether the login session's dictionary says the screen is locked.
    /// The value is a CFBoolean (a CFNumber on some releases), and either
    /// is an NSNumber; a plain Bool cast misses the number.
    static func sessionIsLocked(_ session: [String: Any]?) -> Bool {
        (session?[sessionKey] as? NSNumber)?.boolValue == true
    }

    /// Whether what is in front is the lock screen or the saver.
    static func frontIsLockScreen(_ front: FrontWindowApplication?) -> Bool {
        guard let front else { return false }
        if let bundleID = front.bundleID, lockedFrontBundles.contains(bundleID) { return true }
        return lockedFrontNames.contains(front.name)
    }

    static func isLocked(sessionLocked: Bool, front: FrontWindowApplication?) -> Bool {
        sessionLocked || frontIsLockScreen(front)
    }

    /// What the Mac says now.
    static func currentSessionIsLocked() -> Bool {
        sessionIsLocked(CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    /// Now, with what is in front.
    static func current(front: FrontWindowApplication?) -> Bool {
        isLocked(sessionLocked: currentSessionIsLocked(), front: front)
    }
}
