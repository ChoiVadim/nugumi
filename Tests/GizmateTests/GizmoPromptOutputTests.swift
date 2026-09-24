import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8 N5: a prompt with a collection output failed with "The
/// prompt returned invalid structured outputs. The data couldn't be read",
/// which named neither the output nor the shape it wanted.
@MainActor
final class GizmoPromptOutputTests: XCTestCase {
    private final class Backend: LLMBackend {
        var responses: [String]
        var calls: [(system: String, user: String)] = []
        var answer: ((_ system: String, _ user: String) -> String)?
        init(response: String) { responses = [response] }
        init(responses: [String]) { self.responses = responses }
        init(answer: @escaping (_ system: String, _ user: String) -> String) { responses = []; self.answer = answer }
        func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String {
            calls.append((systemPrompt, userPrompt))
            if let answer { return answer(systemPrompt, userPrompt) }
            return responses.count > 1 ? responses.removeFirst() : responses[0]
        }
        func translate(_ text: String, images: [ImageInput], to targetLanguage: TranslationLanguage, mode: TranslationMode, composition: CompositionSettings?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String { throw GizmoPlatformError.execution("Unexpected translate") }
        func ask(history: [AskGizmateTurn], question: String, image: ImageInput?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> AskGizmateResponse { throw GizmoPlatformError.execution("Unexpected ask") }
    }

    private func dates(_ type: GizmoDataTypeV2) -> GizmoManifestV2 {
        .init(id: "stranger.dates", revision: "1", name: "Dates", origin: .user,
              operations: [.init(id: "extract", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                                 outputs: [.init(name: "dates", type: type)],
                                 execution: .init(runtime: .prompt, instruction: "Find every date."))])
    }

    func testStagingRefusesAPromptOutputAModelCannotShapeAndSaysWhatToDo() {
        for type in [GizmoDataTypeV2.collection, .table, .file, .image] {
            XCTAssertThrowsError(try GizmoComponentCatalog.validate(dates(type))) { error in
                let message = error.localizedDescription
                XCTAssertTrue(message.hasPrefix("output \"dates\" of prompt operation \"extract\" is a \(type.rawValue), and a prompt answers in text"), message)
                XCTAssertTrue(message.contains("Either declare it {\"name\": \"dates\", \"type\": \"text\"}"), message)
                XCTAssertTrue(message.contains("make \"extract\" a python operation, execution {\"runtime\": \"python\", \"entry\": \"main.py\"}, whose script writes the \(type.rawValue) itself: {\"outputs\": {\"dates\": \(GizmoComponentCatalog.promptRefusedShapes[type]!)}}"), message)
                XCTAssertTrue(message.contains("Operations never chain, so a prompt's output cannot feed a python operation in the same run"), message)
                XCTAssertFalse(message.contains("turns it into"), "no single run can turn a prompt's text into it (tester1 round 9 N2)")
            }
        }
        // Annotations are marks on an image the model sees, so they need an
        // image input (GizmoAnnotateDeliveryTests); this fixture has none.
        for type in GizmoComponentCatalog.promptOutputTypes where type != .annotations {
            XCTAssertNoThrow(try GizmoComponentCatalog.validate(dates(type)), type.rawValue)
        }
        // A python operation may return any of them.
        var python = dates(.collection)
        python.operations[0].execution = .init(runtime: .python, entry: "main.py")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(python))
    }

    func testEveryShapeTheRefusalShowsIsAValidValueOfItsType() throws {
        for (type, shape) in GizmoComponentCatalog.promptRefusedShapes {
            let value = try JSONDecoder().decode(GizmoValueV2.self, from: Data(shape.utf8))
            XCTAssertNoThrow(try value.validate(as: type, multiple: false, schema: nil), "\(type.rawValue): \(shape)")
        }
    }

    /// What Reading Inbox's summarize declared until it left on 2026-09-17:
    /// markdown beside a record, from one prompt.
    func testAPromptWithAMarkdownAndARecordOutputStages() throws {
        let manifest = GizmoManifestV2(id: "user.inbox", revision: "1", name: "Inbox", origin: .user, operations: [
            .init(id: "summarize", inputs: [.init(name: "text", type: .text)],
                  outputs: [.init(name: "summary", type: .markdown), .init(name: "selected", type: .record)],
                  execution: .init(runtime: .prompt, instruction: "Return {\"summary\": \"…\", \"selected\": {\"id\": \"…\"}}")),
        ])
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest), "a prompt returns markdown and a record as one object")
    }

    func testAnAnswerThatIsNotTheObjectNamesTheOutputsAndWhatCameBack() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-output-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var manifest = dates(.record)
        manifest.operations[0].outputs.append(.init(name: "count", type: .number))
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.promptExecutor = { context in
            try await GizmoPromptExecutor.execute(context, backend: Backend(response: "Here are the dates: 3 October."), thinking: .low)
        }
        do {
            _ = try await platform.run(gizmoID: manifest.id, operationID: "extract", inputs: ["text": .inline(.string("Fly on 3 October."))], scope: .init(sessionID: "mcp"))
            XCTFail("the run should fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The prompt was asked twice for one JSON object {\"dates\": <object>, \"count\": <number>} and did not return one; the second answer was not JSON: \"Here are the dates: 3 October.\". Say in the instruction what each output holds, or choose a model that follows it better in Settings › Models › Fast, and run it again.")
        }
    }

    /// tester1 round 10 N1: with one record output, gpt-oss:20b answered with
    /// the output contract's own port declarations most runs, because the
    /// contract was that array.
    /// tester1 round 11 N1: a prompt was not told today's date or weekday, so
    /// "next Friday" landed on a Wednesday, and delivery calendar would have
    /// written it. No instruction an agent writes can supply the weekday.
    /// Round 13 N1: told the weekday, gpt-oss:20b still counted "on Monday"
    /// to a Saturday nine times in thirteen, so today and the next seven
    /// days are listed with their weekdays and a relative day is a lookup.
    /// Round 15 N3: handed the table, a model added "(2026-09-22)" after a
    /// "next Tuesday" in an email whose bullets gave no date, so the table
    /// is said to be context for a date the person wrote, never something to add.
    func testEveryPromptIsToldTheLocalDateAndTheNextSevenDaysBeforeItsInstruction() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-date-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "stranger.when", revision: "1", name: "When", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "text", type: .text)],
                               outputs: [.init(name: "when", type: .text)],
                               execution: .init(runtime: .prompt, instruction: "Say when the text means."))])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: [:]).id)
        let seoul = TimeZone(identifier: "Asia/Seoul")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoul
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 17, hour: 2, minute: 7))!
        let backend = Backend(response: "Friday 2026-09-18")
        platform.promptExecutor = { context in
            try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low, now: now, timeZone: seoul)
        }
        _ = try await platform.run(gizmoID: manifest.id, inputs: ["text": .inline(.string("tomorrow at 3"))])
        XCTAssertEqual(backend.calls.first?.system, """
            The current date and time is Thursday, 2026-09-17 02:07 (Asia/Seoul, UTC+09:00). It and the lines below are context for resolving a date the person wrote, never something to add: put a date, weekday or time in an answer only where the input names one or the instruction asks for one, and leave a relative day as the person wrote it ("next Tuesday", without its date) unless the instruction asks for the date.
            A weekday the person names, after "next", "this", "on" or alone, means the first such day after today, one rule for every wording, and this is the date each one means; copy it from here, never count or reason: next Friday = 2026-09-18, this Friday = 2026-09-18; next Saturday = 2026-09-19, this Saturday = 2026-09-19; next Sunday = 2026-09-20, this Sunday = 2026-09-20; next Monday = 2026-09-21, this Monday = 2026-09-21; next Tuesday = 2026-09-22, this Tuesday = 2026-09-22; next Wednesday = 2026-09-23, this Wednesday = 2026-09-23; next Thursday = 2026-09-24, this Thursday = 2026-09-24.
            Resolve "today", "tomorrow" and any other relative day by looking it up in this table of today and the next seven days, never by counting:
            2026-09-17 Thursday (today)
            2026-09-18 Friday (tomorrow)
            2026-09-19 Saturday
            2026-09-20 Sunday
            2026-09-21 Monday
            2026-09-22 Tuesday
            2026-09-23 Wednesday
            2026-09-24 Thursday

            Say when the text means.

            Return only the requested text.
            """)
    }

    /// tester1 round 21: told that "next" means the first such day after
    /// today, gpt-oss:20b still wrote 2026-09-23 for "next Friday" in five
    /// sentences of ten, labelled Friday, on a Thursday. The prompt now
    /// carries the date each "next <weekday>" and "this <weekday>" means,
    /// so a model that copies the pair and reasons about nothing is right
    /// for every sentence of that round: a stub that does exactly that
    /// answers 2026-09-18 for all ten.
    func testNextAndThisWeekdayAreALookupTheModelCopies() async throws {
        let seoul = TimeZone(identifier: "Asia/Seoul")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoul
        let thursday = calendar.date(from: DateComponents(year: 2026, month: 9, day: 17, hour: 9, minute: 41))!
        let lines = GizmoPromptExecutor.dateTable(thursday, in: seoul).components(separatedBy: "\n")
        let lookup = lines[1]
        let pairs = try NSRegularExpression(pattern: #"next (\w+) = (\d{4}-\d{2}-\d{2}), this (\w+) = (\d{4}-\d{2}-\d{2})"#)
            .matches(in: lookup, range: NSRange(lookup.startIndex..., in: lookup))
            .map { match in (1...4).map { String(lookup[Range(match.range(at: $0), in: lookup)!]) } }
        XCTAssertEqual(pairs.map { $0[0] }, ["Friday", "Saturday", "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday"], "each weekday once, tomorrow first, today's a week on")
        XCTAssertEqual(pairs.map { $0[1] }, ["2026-09-18", "2026-09-19", "2026-09-20", "2026-09-21", "2026-09-22", "2026-09-23", "2026-09-24"])
        for pair in pairs {
            XCTAssertEqual(pair[0], pair[2], "next and this name the same weekday")
            XCTAssertEqual(pair[1], pair[3], "one rule for both: the first such day after today")
        }
        XCTAssertTrue(lookup.hasPrefix("A weekday the person names, after \"next\", \"this\", \"on\" or alone, means the first such day after today, one rule for every wording, and this is the date each one means; copy it from here, never count or reason: next Friday = 2026-09-18, this Friday = 2026-09-18; "), lookup)

        // The stub is the lookup and nothing else: the "next <weekday>" or
        // "this <weekday>" the sentence holds, found in the second line,
        // whatever its case in the sentence.
        let backend = Backend { system, user in
            let phrase = try! NSRegularExpression(pattern: #"\b(next|this) (monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#, options: .caseInsensitive)
            guard let found = phrase.firstMatch(in: user, range: NSRange(user.startIndex..., in: user)),
                  let range = Range(found.range, in: user) else { return "no weekday" }
            let entry = try! NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: String(user[range])) + #" = (\d{4}-\d{2}-\d{2})"#, options: .caseInsensitive)
            guard let match = entry.firstMatch(in: system, range: NSRange(system.startIndex..., in: system)),
                  let date = Range(match.range(at: 1), in: system) else { return "not listed" }
            return String(system[date])
        }
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-date-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "stranger.when", revision: "1", name: "When", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "text", type: .text)],
                               outputs: [.init(name: "start", type: .text)],
                               execution: .init(runtime: .prompt, instruction: "Give the date the text means, as yyyy-MM-dd."))])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: [:]).id)
        platform.promptExecutor = { context in
            try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low, now: thursday, timeZone: seoul)
        }
        let round21 = [
            "Can we meet next Friday at 10:00 in the lobby?", "Can we do lunch next Friday at 12:30?",
            "Let's review the draft next Friday at 4pm.", "Dinner with Mia next Friday, 7pm?",
            "Remind me to renew my passport next Friday at 9.", "The invoice is due next Friday at 17:00.",
            "next friday 9am standup moved to room B", "Could you send the slides by next Friday at noon?",
            "We fly out next Friday morning at 6:45.", "Next Friday works for me, say 3pm at the cafe?",
        ]
        for sentence in round21 {
            let run = try await platform.run(gizmoID: manifest.id, inputs: ["text": .inline(.string(sentence))])
            XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["start"])), .string("2026-09-18"), sentence)
        }
        // The round's controls, and today's weekday, which is a week on.
        for (sentence, date) in [("next Tuesday at 3", "2026-09-22"), ("this Wednesday works", "2026-09-23"), ("this Thursday, then", "2026-09-24"), ("this Friday at noon", "2026-09-18")] {
            let run = try await platform.run(gizmoID: manifest.id, inputs: ["text": .inline(.string(sentence))])
            XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["start"])), .string(date), sentence)
        }
    }

    func testTheDateTableHasOneFixedFormatWhateverTheZoneAndCrossesADaylightSavingChange() {
        func table(_ identifier: String, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> [String] {
            let zone = TimeZone(identifier: identifier)!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let now = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
            return GizmoPromptExecutor.dateTable(now, in: zone).components(separatedBy: "\n")
        }
        XCTAssertTrue(table("America/Los_Angeles", 9, 17, 14, 5)[0].hasPrefix("The current date and time is Thursday, 2026-09-17 14:05 (America/Los_Angeles, UTC-07:00)."), table("America/Los_Angeles", 9, 17, 14, 5)[0])
        XCTAssertTrue(table("Asia/Kolkata", 9, 17, 0, 0)[0].hasPrefix("The current date and time is Thursday, 2026-09-17 00:00 (Asia/Kolkata, UTC+05:30)."), table("Asia/Kolkata", 9, 17, 0, 0)[0])
        XCTAssertTrue(table("Atlantic/Reykjavik", 9, 17, 23, 59)[0].hasPrefix("The current date and time is Thursday, 2026-09-17 23:59 (Atlantic/Reykjavik, UTC+00:00)."), table("Atlantic/Reykjavik", 9, 17, 23, 59)[0])
        XCTAssertEqual(table("Atlantic/Reykjavik", 9, 17, 23, 59).count, 11, "the header, the weekday lookup, the table's intro, today and seven more days")
        XCTAssertEqual(Array(table("Asia/Kolkata", 9, 17, 0, 0).dropFirst()), Array(table("Atlantic/Reykjavik", 9, 17, 23, 59).dropFirst()), "the same lookup and eight local days whatever the zone")

        // Daylight saving ends in Los Angeles on Sunday 2026-11-01: eight
        // consecutive dates, each once, with 11-01 a Sunday.
        XCTAssertEqual(Array(table("America/Los_Angeles", 10, 29, 14, 5).dropFirst(3)), [
            "2026-10-29 Thursday (today)", "2026-10-30 Friday (tomorrow)", "2026-10-31 Saturday", "2026-11-01 Sunday",
            "2026-11-02 Monday", "2026-11-03 Tuesday", "2026-11-04 Wednesday", "2026-11-05 Thursday",
        ])
    }

    func testAPromptAnswerThatEchoesTheContractIsAskedForAgainWithWhatWasWrong() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-output-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "stranger.event", revision: "1", name: "Event", origin: .user,
            operations: [.init(id: "extract", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                               outputs: [.init(name: "event", type: .record)],
                               execution: .init(runtime: .prompt, instruction: "Read the event in the text. Return {\"event\": {\"title\": \"…\", \"where\": \"…\"}}."))])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let echo = #"[{"acquisition": [], "multiple": false, "name": "event", "required": true, "retain": false, "type": "record"}]"#
        let backend = Backend(responses: [echo, "```json\n{\"event\": {\"title\": \"Lunch\", \"where\": \"Cafe\"}}\n```"])
        platform.promptExecutor = { context in try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low) }
        let run = try await platform.run(gizmoID: manifest.id, operationID: "extract", inputs: ["text": .inline(.string("Lunch at Cafe."))], scope: .init(sessionID: "mcp"))
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["event"])), .object(["title": .string("Lunch"), "where": .string("Cafe")]))

        XCTAssertEqual(backend.calls.count, 2)
        let system = backend.calls[0].system
        XCTAssertTrue(system.contains("This is its shape, not its content"), system)
        XCTAssertTrue(system.contains("```\n{\"event\": <object>}\n```"), system)
        for field in ["acquisition", "retain", "required", "multiple"] {
            XCTAssertFalse(system.contains(field), "the contract shows the object to return, not the port's \(field)")
        }
        XCTAssertEqual(backend.calls[1].system, system)
        XCTAssertTrue(backend.calls[1].user.hasSuffix("Your previous answer was rejected: was an array, not one object keyed by output name. Answer again with only the JSON object."), backend.calls[1].user)
    }

    func testTheContractSpellsEachOutputsTypeAndAWrongTypeIsRetried() async throws {
        let ports: [GizmoPortV2] = [.init(name: "summary", type: .markdown), .init(name: "tags", type: .text, multiple: true),
                                    .init(name: "urgent", type: .boolean, required: false),
                                    .init(name: "target", type: .record, schema: .object(["type": .string("object"), "required": .array([.string("id")])]))]
        XCTAssertEqual(GizmoPromptExecutor.shape(ports), #"{"summary": <markdown string>, "tags": [<string>, …], "urgent": <true or false> (optional), "target": <object matching the JSON schema {"required":["id"],"type":"object"}>}"#)

        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-output-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var manifest = dates(.record)
        manifest.operations[0].outputs.append(.init(name: "count", type: .number))
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let backend = Backend(responses: [#"{"dates": "3 October", "count": 1}"#, #"{"dates": {"first": "3 October"}, "count": 1}"#])
        platform.promptExecutor = { context in try await GizmoPromptExecutor.execute(context, backend: backend, thinking: .low) }
        let run = try await platform.run(gizmoID: manifest.id, operationID: "extract", inputs: ["text": .inline(.string("Fly on 3 October."))], scope: .init(sessionID: "mcp"))
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["count"])), .number(1))
        XCTAssertTrue(backend.calls[1].user.contains("rejected: has \"dates\" that is wrong: Expected record data but found a string."), backend.calls[1].user)
    }
}
