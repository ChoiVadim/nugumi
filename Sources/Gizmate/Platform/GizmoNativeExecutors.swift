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

    /// A delivery writes the text it delivered to every output it declares,
    /// and logs the line saying what it did, as every native action does.
    static func delivered(_ text: String, context: GizmoExecutionContext, receipt: [String: GizmoValueV2] = [:]) -> GizmoExecutionResult {
        .init(outputs: Dictionary(uniqueKeysWithValues: context.operation.outputs.map { ($0.name, .string(text)) }),
              logs: deliveryLine(context.operation.execution.capability, text: text, name: context.package.manifest.name, receipt: receipt),
              receipt: receipt)
    }

    /// A delivery that delivered nothing, and why: the text still goes to the
    /// outputs it declares (what would have been read), the reason's first
    /// sentence is its line, and its deliveries entry says delivered false
    /// with the whole of it.
    static func undelivered(_ text: String, reason: String, context: GizmoExecutionContext, receipt: [String: GizmoValueV2] = [:]) -> GizmoExecutionResult {
        .init(outputs: Dictionary(uniqueKeysWithValues: context.operation.outputs.map { ($0.name, .string(text)) }),
              logs: GizmoDeliveryReceipt.headline(of: reason), receipt: receipt, undelivered: reason)
    }

    /// What a delivery did, in the person's words: the line the Ring confirms
    /// a tool that declares no outputs with, and the text of the confirmation
    /// a run of one answers with over MCP. A no-output speak answered only
    /// its deliveries entry, where the guide promised a confirmation
    /// (tester1 round 19, D6).
    static func deliveryLine(_ capability: String?, text: String, name: String, receipt: [String: GizmoValueV2]) -> String {
        func counted(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }
        switch capability {
        case "delivery.speak":
            var words = 0
            text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
            var line = "Spoke " + counted(words, "word")
            if let code = receipt["language"]?.stringValue {
                line += " in " + (Locale(identifier: "en").localizedString(forIdentifier: code) ?? code)
            }
            if let voice = receipt["voice"]?.stringValue {
                line += receipt["engine"]?.stringValue == "OpenAI" ? " with OpenAI's \(voice) voice" : " with \(voice)"
            }
            return line + "."
        case "delivery.clipboard": return "Copied \(counted(text.count, "character")) to the clipboard."
        case "delivery.notes": return "Saved a note titled \(name)."
        case "delivery.notification": return "Showed a notification titled \(receipt["title"]?.stringValue ?? name)."
        case "delivery.replace": return "Replaced the selection with \(counted(text.count, "character"))."
        default: return ""
        }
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
        return .init(outputs: ["file": file], logs: "Showed \(path) in Finder.", receipt: ["path": .string(path)])
    }

    /// `delivery.annotate`: the marks drawn over the screen the image input
    /// was captured from, the overlay Ask draws. "It shows me step by step
    /// where to click" could only be built as text in a window: a prompt
    /// could not return marks, and nothing drew them where the person
    /// looks (2026-09-24). The screen is found from the image's own bytes,
    /// since a picture from anywhere else has no place on this screen.
    static func annotate(_ context: GizmoExecutionContext, screenFrame: (Data) -> CGRect?,
                         draw: ([AskGizmateAnnotation], CGRect) -> Void) throws -> GizmoExecutionResult {
        guard let marks = context.inputs["marks"] else { throw GizmoPlatformError.missingInput("marks") }
        guard let image = context.inputs["image"], let path = image["path"]?.stringValue else {
            throw GizmoPlatformError.execution("delivery annotate draws over the screen an image input captured, and this operation has no image input acquired from screen, drawnScreen or drawnScreenshot.")
        }
        let file = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: context.scope.fileRoots)
        guard let frame = screenFrame(try Data(contentsOf: file, options: .mappedIfSafe)) else {
            return .init(outputs: ["marks": marks], undelivered: "image \"\(path)\" was not captured from this Mac's screen in this session, so there is no place on the screen to draw its marks.")
        }
        let shapes = ((try? marks.decode([GizmoAnnotationV2].self)) ?? []).compactMap(askShape).filter(\.isValid)
        guard !shapes.isEmpty else {
            return .init(outputs: ["marks": marks], undelivered: "no drawable marks: each is an ellipse or rectangle with geometry x, y, width, height, an arrow with fromX, fromY, toX, toY, or a label with x, y and a label, every coordinate a fraction from 0 to 1 of the image.")
        }
        draw(shapes, frame)
        return .init(outputs: ["marks": marks], logs: "Drew \(shapes.count) mark\(shapes.count == 1 ? "" : "s") on the screen.",
                     receipt: ["marks": .number(Double(shapes.count))])
    }

    /// One V2 mark as the shape Ask's overlay draws: a rectangle or an
    /// ellipse by its top-left corner and size, as the annotations view
    /// reads them, becomes Ask's centre and size.
    static func askShape(_ mark: GizmoAnnotationV2) -> AskGizmateAnnotation? {
        let g = mark.geometry
        let color = mark.data?["color"]?.stringValue
        switch mark.kind {
        case "ellipse", "rectangle":
            guard let x = g["x"]?.numberValue, let y = g["y"]?.numberValue,
                  let w = g["width"]?.numberValue, let h = g["height"]?.numberValue else { return nil }
            return .init(type: mark.kind == "ellipse" ? .ellipse : .rect, cx: x + w / 2, cy: y + h / 2, w: w, h: h,
                         fromX: nil, fromY: nil, toX: nil, toY: nil, x: nil, y: nil, text: nil, color: color)
        case "arrow":
            return .init(type: .arrow, cx: nil, cy: nil, w: nil, h: nil,
                         fromX: g["fromX"]?.numberValue, fromY: g["fromY"]?.numberValue,
                         toX: g["toX"]?.numberValue, toY: g["toY"]?.numberValue, x: nil, y: nil, text: nil, color: color)
        case "label":
            return .init(type: .label, cx: nil, cy: nil, w: nil, h: nil, fromX: nil, fromY: nil, toX: nil, toY: nil,
                         x: g["x"]?.numberValue, y: g["y"]?.numberValue, text: mark.label, color: color)
        default: return nil
        }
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
        if let image = context.inputs["text"], let path = image["path"]?.stringValue {
            return try copyImage(image, at: path, context: context, to: pasteboard)
        }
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

    /// A picture goes on the clipboard as PNG and TIFF, the two every Mac app
    /// pastes; a file that is not an image is refused by name.
    private static func copyImage(_ image: GizmoValueV2, at path: String, context: GizmoExecutionContext, to pasteboard: NSPasteboard) throws -> GizmoExecutionResult {
        let file = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: context.scope.fileRoots, maximumBytes: GizmoImageInputs.maximumBytes)
        let data = try Data(contentsOf: file)
        guard let bitmap = NSBitmapImageRep(data: data), let tiff = bitmap.tiffRepresentation else {
            throw GizmoPlatformError.execution("input \"text\": \"\(path)\" is not an image: what it holds is none of \(GizmoImageInputs.formatNames). Pass text or an image value.")
        }
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        guard let png = isPNG ? data : bitmap.representation(using: .png, properties: [:]) else {
            throw GizmoPlatformError.execution("input \"text\": \"\(path)\" could not be encoded as PNG for the clipboard.")
        }
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        pasteboard.setData(tiff, forType: .tiff)
        var receipt: [String: GizmoValueV2] = ["bytes": .number(Double(png.count))]
        if context.sensitive {
            pasteboard.setData(Data(), forType: ClipboardWatcher.concealedTypes[0])
            receipt["concealed"] = .bool(true)
        }
        return .init(outputs: Dictionary(uniqueKeysWithValues: context.operation.outputs.map { ($0.name, image) }),
                     logs: "Copied a \(bitmap.pixelsWide)×\(bitmap.pixelsHigh) image to the clipboard.", receipt: receipt)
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
