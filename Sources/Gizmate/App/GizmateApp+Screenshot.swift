import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import CoreText
import CryptoKit
import Darwin
import Foundation
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications
import Vision

extension GizmateApp {
    /// Relaunch Gizmate reliably without depending on macOS's TCC "Quit &
    /// Reopen" — that path is flaky for LSUIElement agent apps (it quits but
    /// doesn't reopen) and gets confused when more than one copy of
    /// com.gizmate.app is registered. Detach a helper that waits for us to fully
    /// exit, then reopens our exact bundle. Falls back to a plain quit in dev
    /// (`swift run`), where there is no .app to reopen.
    @MainActor
    private func relaunchApp() {
        guard isRunningFromAppBundle else {
            NSApp.terminate(nil)
            return
        }
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"\(path)\""]
        try? task.run()
        NSApp.terminate(nil)
    }

    @MainActor
    func presentCaptureError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)

        if let screenshotError = error as? ScreenshotTranslationError,
           case .screenRecordingPermissionDenied = screenshotError {
            // First time: surface macOS's native Screen Recording prompt — this
            // call also registers Gizmate in the Privacy list. It's a no-op once
            // the user has answered, so only then fall back to the guide-to-
            // Settings alert. Shared flag keeps this in sync with onboarding.
            let requestedKey = "permissionsOnboarding.screenCaptureRequested"
            if !CGPreflightScreenCaptureAccess(),
               !UserDefaults.standard.bool(forKey: requestedKey) {
                UserDefaults.standard.set(true, forKey: requestedKey)
                _ = CGRequestScreenCaptureAccess()
                startScreenRecordingTrustWatcher()
                return
            }
            Task {
                let response = await GizmateAlertController(
                    title: "Screen recording required",
                    message: screenshotError.localizedDescription,
                    primaryButtonTitle: "Open settings",
                    secondaryButtonTitle: "Quit & Reopen"
                ).present()
                switch response {
                case .alertFirstButtonReturn:
                    let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
                    NSWorkspace.shared.open(url)
                case .alertSecondButtonReturn:
                    relaunchApp()
                default:
                    break
                }
            }
            return
        }

        Task {
            _ = await GizmateAlertController(
                title: "Screen capture failed",
                message: error.localizedDescription,
                primaryButtonTitle: "OK"
            ).present()
        }
    }

    /// Returns at once; the card waits for its OK on its own.
    @MainActor
    func presentErrorAlert(_ message: String, title: String) {
        NSApp.activate(ignoringOtherApps: true)
        Task {
            _ = await GizmateAlertController(
                title: title,
                message: message,
                primaryButtonTitle: "OK"
            ).present()
        }
    }

    /// Takes the screen area a `.screenshot` or `.screenshotText` tool runs on.
    ///
    /// Same drag as screen reading. When it reads text it also hides Gizmate's
    /// own windows, whose labels would end up in what Vision reads. Vision runs only
    /// when the tool actually asked for text — a tool that wants the PNG should
    /// not pay for recognition it will never look at.
    @MainActor
    func captureToolScreenshot(readingText: Bool) async throws -> ToolScreenshot {
        // Only a capture read for text hides Gizmate: a picture taken for the
        // person shows what was on their screen, Gizmate included. Hiding it
        // there too made the Screenshot gizmo leave Gizmate out of every shot
        // with Invisible off; Invisible already keeps it out of any capture.
        if readingText { Self.hideAppWindowsFromScreenCapture() }
        let imageURL: URL
        do {
            imageURL = try await ScreenshotCapture.captureInteractiveArea()
        } catch {
            if readingText { Self.restoreAppWindowSharing() }
            throw error
        }
        if readingText { Self.restoreAppWindowSharing() }

        guard readingText else {
            return ToolScreenshot(imageURL: imageURL, text: "")
        }
        do {
            let text = try await ImageTextRecognizer.recognizeText(in: imageURL)
            return ToolScreenshot(
                imageURL: imageURL,
                text: text.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            try? FileManager.default.removeItem(at: imageURL)
            throw error
        }
    }

    /// Gizmate's own windows stay out of the person's captures: their labels
    /// would end up in the picture and in whatever is read out of it.
    ///
    /// Counted, because captures overlap: a second one used to snapshot the
    /// windows the first had already hidden and then "restore" them to hidden,
    /// so every Gizmate window stayed out of every screenshot (the person's
    /// own included) until the app quit, as if Invisible were on. The first
    /// capture takes the snapshot and the last one to finish puts it back.
    @MainActor
    static func hideAppWindowsFromScreenCapture() {
        CaptureHiding.begin()
    }

    @MainActor
    static func restoreAppWindowSharing() {
        CaptureHiding.end()
    }
}

@MainActor
enum CaptureHiding {
    private static var depth = 0
    private static var saved: [(window: NSWindow, sharingType: NSWindow.SharingType)] = []

    static func begin(windows: [NSWindow] = NSApp.windows) {
        depth += 1
        guard depth == 1 else { return }
        saved = windows.map { ($0, $0.sharingType) }
        windows.forEach { $0.sharingType = .none }
    }

    static func end() {
        guard depth > 0 else { return }
        depth -= 1
        guard depth == 0 else { return }
        saved.forEach { $0.window.sharingType = $0.sharingType }
        saved = []
    }
}
