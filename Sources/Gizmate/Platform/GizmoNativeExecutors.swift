import AppKit
import Foundation
import Vision
import GizmateToolAgentCore

enum GizmoNativeExecutors {
    /// The text a delivery acts on. The port contract was checked at staging
    /// (`GizmoComponentCatalog.validate`); `source` is the name gizmos saved
    /// before that check used.
    static func deliveryText(_ context: GizmoExecutionContext) throws -> String {
        guard let text = context.inputs["text"]?.stringValue ?? context.inputs["source"]?.stringValue else {
            throw GizmoPlatformError.missingInput("text")
        }
        return text
    }

    /// `calendar.events`: the person's events from now over a window of
    /// `config.hours` or `config.days` (24 hours by default), soonest first,
    /// at most `config.limit`, as a table and as one line each. Access is
    /// the person's to give, once, from the app; a build that cannot ask
    /// says so instead of letting EventKit end the process.
    static func calendarEvents(_ context: GizmoExecutionContext, source: any CalendarEventSource,
                               now: Date = Date(), canAsk: Bool = EventKitCalendarSource.canAsk) async throws -> GizmoExecutionResult {
        guard canAsk else {
            throw GizmoPlatformError.execution(EventKitCalendarSource.cannotAskReason)
        }
        guard await source.requestAccess() else { throw GizmoPlatformError.permissionRequired("Calendar") }
        let config = context.operation.execution.config
        let hours = config["hours"]?.numberValue ?? config["days"]?.numberValue.map { $0 * 24 } ?? 24
        var events = try await source.events(from: now, to: now.addingTimeInterval(hours * 3600)).sorted { $0.start < $1.start }
        if let limit = config["limit"]?.numberValue, limit >= 0 { events = Array(events.prefix(Int(limit))) }
        let iso = ISO8601DateFormatter()
        let clock = DateFormatter()
        clock.timeStyle = .short
        clock.dateStyle = .none
        let table = GizmoTableValueV2(
            columns: [.init(name: "title", type: .text, label: "Title"), .init(name: "start", type: .text, label: "Start"),
                      .init(name: "end", type: .text, label: "End"), .init(name: "calendar", type: .text, label: "Calendar"),
                      .init(name: "location", type: .text, label: "Location")],
            rows: events.map { event in
                .init(id: event.id, values: ["title": .string(event.title), "start": .string(iso.string(from: event.start)),
                                             "end": .string(iso.string(from: event.end)), "calendar": .string(event.calendar),
                                             "location": .string(event.location ?? "")])
            })
        let lines = events.map { event in
            "\(clock.string(from: event.start))–\(clock.string(from: event.end)) \(event.title) (\(event.calendar))" + (event.location.map { " · " + $0 } ?? "")
        }
        let window = hours == 24 ? "24 hours" : hours.truncatingRemainder(dividingBy: 24) == 0 ? "\(Int(hours / 24)) days" : "\(Int(hours)) hours"
        let text = lines.isEmpty ? "No events in the next \(window)." : lines.joined(separator: "\n")
        return .init(outputs: ["events": try .init(encoding: table), "text": .string(text)])
    }

    /// `calendar.createEvent`: one event from the `event` record, into the
    /// calendar it or `config.calendar` names, else the person's default.
    /// The record is read before access is asked, so a bad record never
    /// prompts. tester1 round 10, request 6: "turn the selection into a
    /// calendar event" had no way to write a calendar.
    static func createCalendarEvent(_ context: GizmoExecutionContext, source: any CalendarEventSource,
                                    canAsk: Bool = EventKitCalendarSource.canAsk) async throws -> GizmoExecutionResult {
        guard canAsk else { throw GizmoPlatformError.execution(EventKitCalendarSource.cannotAskReason) }
        let draft = try CalendarEventDraft(record: context.inputs["event"], config: context.operation.execution.config)
        guard await source.requestAccess() else { throw GizmoPlatformError.permissionRequired("Calendar") }
        let created = try await source.createEvent(draft)
        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .none
        let clock = DateFormatter()
        clock.dateStyle = .none
        clock.timeStyle = .short
        let when = draft.allDay ? "\(day.string(from: created.start)), all day"
            : "\(day.string(from: created.start)) \(clock.string(from: created.start))–\(clock.string(from: created.end))"
        let text = "Added \"\(created.title)\" to \(created.calendar), \(when)."
        return .init(outputs: ["eventID": .string(created.id), "text": .string(text)], logs: text,
                     receipt: ["eventID": .string(created.id), "calendar": .string(created.calendar)])
    }

    /// A delivery writes the text it delivered to every output it declares.
    static func delivered(_ text: String, context: GizmoExecutionContext, receipt: [String: GizmoValueV2] = [:]) -> GizmoExecutionResult {
        .init(outputs: Dictionary(uniqueKeysWithValues: context.operation.outputs.map { ($0.name, .string(text)) }), receipt: receipt)
    }

    /// Shows the person's file, not Gizmate's copy of it: `originalPath` when
    /// the file came in as an input, `path` for a file a gizmo made. A text
    /// value is a path a script wrote somewhere the person asked for (a
    /// dated folder on the Desktop), which a file output cannot hold, since
    /// a file output must be under the workspace (tester1 round 15,
    /// request 5).
    static func reveal(_ context: GizmoExecutionContext,
                       select: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }) throws -> GizmoExecutionResult {
        guard let file = context.inputs["file"] else { throw GizmoPlatformError.missingInput("file") }
        let path: String
        if let text = file.stringValue {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw GizmoPlatformError.execution("The path to show in Finder is empty.") }
            path = (trimmed as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else {
                throw GizmoPlatformError.execution("\(trimmed) is not a file or folder on this Mac, so there is nothing to show in Finder.")
            }
        } else {
            guard let named = file["originalPath"]?.stringValue ?? file["path"]?.stringValue else { throw GizmoPlatformError.missingInput("file") }
            path = named
            guard FileManager.default.fileExists(atPath: path) else {
                throw GizmoPlatformError.execution("\(path) no longer exists, so there is nothing to show in Finder.")
            }
        }
        select([URL(fileURLWithPath: path)])
        return .init(outputs: ["file": file], receipt: ["path": .string(path)])
    }

    /// `delivery.notification`: the gizmo's name is the title and the text
    /// the body; `post` shows it. tester1 round 12, request 5: a reminder
    /// had no way to notify, and a note is silent.
    static func notify(_ context: GizmoExecutionContext, post: (String, String) throws -> Void) throws -> GizmoExecutionResult {
        let text = try deliveryText(context)
        let title = context.package.manifest.name
        try post(title, text)
        return delivered(text, context: context, receipt: ["title": .string(title)])
    }

    /// A sensitive output's copy carries the concealed mark password
    /// managers use, so clipboard history tools skip it and Gizmate's own
    /// residents do too (tester1 round 12 N4).
    static func copy(_ context: GizmoExecutionContext, to pasteboard: NSPasteboard = .general) throws -> GizmoExecutionResult {
        let text = try deliveryText(context)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        var receipt: [String: GizmoValueV2] = ["bytes": .number(Double(text.utf8.count))]
        if context.sensitive {
            pasteboard.setData(Data(), forType: ClipboardWatcher.concealedTypes[0])
            receipt["concealed"] = .bool(true)
        }
        return delivered(text, context: context, receipt: receipt)
    }

    static func captureExtract(_ context: GizmoExecutionContext) async throws -> GizmoExecutionResult {
        guard let image = context.inputs["image"], let path = image["path"]?.stringValue else { throw GizmoPlatformError.missingInput("image") }
        let file = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: context.scope.fileRoots)
        let observations: [(String, Double, Double, Double, Double)] = try await Task.detached {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(url: file).perform([request])
            return (request.results ?? []).compactMap { item in
                guard let text = item.topCandidates(1).first?.string else { return nil }
                let box = item.boundingBox
                return (text, Double(box.minX), Double(1 - box.maxY), Double(box.width), Double(box.height))
            }
        }.value
        try Task.checkCancellation()
        let annotations = observations.enumerated().map { index, item in
            GizmoAnnotationV2(id: "line-\(index)", kind: "rectangle",
                geometry: .object(["x": .number(item.1), "y": .number(item.2), "width": .number(item.3), "height": .number(item.4)]), label: item.0)
        }
        return .init(outputs: ["image": image, "text": .string(observations.map { $0.0 }.joined(separator: "\n")),
                               "annotations": try .init(encoding: annotations)])
    }
}
