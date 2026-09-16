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

@MainActor
private final class GizmateModalPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        EditKeyEquivalent.perform(event, in: self) || super.performKeyEquivalent(with: event)
    }
}

final class GizmateAlertController: NSWindowController, NSWindowDelegate {
    private static let horizontalPadding: CGFloat = 16
    private static let verticalPadding: CGFloat = 16
    private static let shadowMargin: CGFloat = 30
    private static let cornerRadius: CGFloat = 28
    private static let iconSize = NSSize(width: 42, height: 34)
    private static let textGap: CGFloat = 10
    private static let minTextWidth: CGFloat = 168
    private static let maxTextWidth: CGFloat = 300
    private static let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    private static let messageFont = NSFont.systemFont(ofSize: 12, weight: .regular)

    private struct AlertLayout {
        let cardSize: NSSize
        let textWidth: CGFloat
    }

    init(
        title: String,
        message: String,
        primaryButtonTitle: String,
        secondaryButtonTitle: String? = nil
    ) {
        let layout = Self.layout(
            title: title,
            message: message,
            primaryButtonTitle: primaryButtonTitle,
            secondaryButtonTitle: secondaryButtonTitle
        )
        let windowSize = NSSize(
            width: layout.cardSize.width + Self.shadowMargin * 2,
            height: layout.cardSize.height + Self.shadowMargin * 2
        )
        let panel = GizmateModalPanel(
            contentRect: NSRect(origin: .zero, size: windowSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        InvisibilityState.apply(to: panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true

        super.init(window: panel)
        panel.delegate = self
        buildUI(
            in: panel,
            windowSize: windowSize,
            layout: layout,
            title: title,
            message: message,
            primaryButtonTitle: primaryButtonTitle,
            secondaryButtonTitle: secondaryButtonTitle
        )
    }

    required init?(coder: NSCoder) {
        nil
    }

    /// The caller of `present()`, while its card waits for an answer.
    private var answer: ((NSApplication.ModalResponse) -> Void)?

    /// The card as an awaited answer, never a modal session. A card run
    /// modally from a task on the main actor stopped every other task and
    /// every main-queue source until it was answered: the MCP socket served
    /// nobody while a consent card (tester1 N9) or a "No text selected" alert
    /// (round 7 N1) waited on a display nobody watched. It is not app-modal
    /// either, so the ring and the edges keep working while it waits.
    func present() async -> NSApplication.ModalResponse {
        guard let window else { return .cancel }
        return await withCheckedContinuation { continuation in
            answer = { continuation.resume(returning: $0) }
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            self.finish(.cancel)
        }
    }

    private func buildUI(
        in panel: NSPanel,
        windowSize: NSSize,
        layout: AlertLayout,
        title: String,
        message: String,
        primaryButtonTitle: String,
        secondaryButtonTitle: String?
    ) {
        let rootView = NSView(frame: NSRect(origin: .zero, size: windowSize))
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.clear.cgColor
        rootView.layer?.masksToBounds = false
        panel.contentView = rootView

        let glass = GlassHostView(
            frame: NSRect(origin: NSPoint(x: Self.shadowMargin, y: Self.shadowMargin), size: layout.cardSize),
            cornerRadius: Self.cornerRadius,
            tintColor: nil,
            style: .regular
        )
        glass.wantsLayer = true
        glass.layer?.masksToBounds = false
        glass.layer?.shadowColor = NSColor.black.cgColor
        glass.layer?.shadowOpacity = 0.24
        glass.layer?.shadowRadius = 18
        glass.layer?.shadowOffset = CGSize(width: 0, height: -4)
        glass.layer?.shadowPath = CGPath(
            roundedRect: NSRect(origin: .zero, size: layout.cardSize),
            cornerWidth: Self.cornerRadius,
            cornerHeight: Self.cornerRadius,
            transform: nil
        )
        glass.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(glass)
        let contentView = glass.contentView

        let iconColumn = NSView()
        iconColumn.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView(image: NSApp.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = Self.titleFont
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let messageLabel = NSTextField(wrappingLabelWithString: message)
        messageLabel.font = Self.messageFont
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.maximumNumberOfLines = 0
        messageLabel.preferredMaxLayoutWidth = layout.textWidth
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        let primaryButton = makeButton(title: primaryButtonTitle, action: #selector(primaryTapped))

        contentView.addSubview(iconColumn)
        iconColumn.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(messageLabel)
        contentView.addSubview(primaryButton)

        var constraints: [NSLayoutConstraint] = [
            glass.topAnchor.constraint(equalTo: rootView.topAnchor, constant: Self.shadowMargin),
            glass.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: Self.shadowMargin),
            glass.widthAnchor.constraint(equalToConstant: layout.cardSize.width),
            glass.heightAnchor.constraint(equalToConstant: layout.cardSize.height),

            iconColumn.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.verticalPadding),
            iconColumn.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalPadding),
            iconColumn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.verticalPadding),
            iconColumn.widthAnchor.constraint(equalToConstant: Self.iconSize.width),

            iconView.centerXAnchor.constraint(equalTo: iconColumn.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconColumn.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: Self.iconSize.width),
            iconView.heightAnchor.constraint(equalToConstant: Self.iconSize.height),

            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.verticalPadding + 1),
            titleLabel.leadingAnchor.constraint(equalTo: iconColumn.trailingAnchor, constant: Self.textGap),
            titleLabel.widthAnchor.constraint(equalToConstant: layout.textWidth),

            messageLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            messageLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            primaryButton.heightAnchor.constraint(equalToConstant: 30),
            primaryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.buttonWidth(for: primaryButtonTitle)),
            primaryButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.verticalPadding)
        ]

        if let secondaryButtonTitle {
            let secondaryButton = makeButton(title: secondaryButtonTitle, action: #selector(secondaryTapped))
            contentView.addSubview(secondaryButton)
            constraints.append(contentsOf: [
                secondaryButton.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
                secondaryButton.trailingAnchor.constraint(equalTo: primaryButton.leadingAnchor, constant: -8),
                secondaryButton.bottomAnchor.constraint(equalTo: primaryButton.bottomAnchor),
                secondaryButton.heightAnchor.constraint(equalTo: primaryButton.heightAnchor),
                secondaryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.buttonWidth(for: secondaryButtonTitle)),
                secondaryButton.widthAnchor.constraint(equalTo: primaryButton.widthAnchor),

                primaryButton.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor)
            ])
        } else {
            constraints.append(contentsOf: [
                primaryButton.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
                primaryButton.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor)
            ])
        }

        constraints.append(primaryButton.topAnchor.constraint(greaterThanOrEqualTo: messageLabel.bottomAnchor, constant: 12))
        NSLayoutConstraint.activate(constraints)
    }

    private func makeButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        button.focusRingType = .none
        return button
    }

    @objc private func primaryTapped() {
        close(with: .alertFirstButtonReturn)
    }

    @objc private func secondaryTapped() {
        close(with: .alertSecondButtonReturn)
    }

    private func close(with response: NSApplication.ModalResponse) {
        finish(response)
        window?.orderOut(nil)
    }

    private func finish(_ response: NSApplication.ModalResponse) {
        guard let answer else { return }
        self.answer = nil
        answer(response)
    }

    private static func layout(
        title: String,
        message: String,
        primaryButtonTitle: String,
        secondaryButtonTitle: String?
    ) -> AlertLayout {
        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: titleFont]).width)
        let messageSingleLineWidth = ceil((message as NSString).size(withAttributes: [.font: messageFont]).width)
        let primaryButtonWidth = buttonWidth(for: primaryButtonTitle)
        let buttonWidth: CGFloat
        if let secondaryButtonTitle {
            let secondaryButtonWidth = Self.buttonWidth(for: secondaryButtonTitle)
            buttonWidth = max(primaryButtonWidth, secondaryButtonWidth) * 2 + 8
        } else {
            buttonWidth = primaryButtonWidth
        }

        let textWidth = min(
            max(max(titleWidth, messageSingleLineWidth, buttonWidth), minTextWidth),
            maxTextWidth
        )
        let messageHeight = ceil((message as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: messageFont]
        ).height)
        let textBlockHeight = ceil(titleFont.boundingRectForFont.height) + 4 + messageHeight
        let height = verticalPadding + max(iconSize.height, textBlockHeight + 12 + 30) + verticalPadding
        let width = horizontalPadding * 2 + iconSize.width + textGap + textWidth
        return AlertLayout(
            cardSize: NSSize(width: ceil(width), height: max(112, ceil(height))),
            textWidth: textWidth
        )
    }

    private static func buttonWidth(for title: String) -> CGFloat {
        let titleWidth = ceil((title as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold)
        ]).width)
        return max(54, titleWidth + 28)
    }
}

