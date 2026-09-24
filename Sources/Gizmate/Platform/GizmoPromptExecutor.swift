import Foundation
import GizmateToolAgentCore

/// The Settings › Models slot a prompt operation runs on, named in its
/// `execution.config.model`, with that slot's model and thinking level.
///
/// tester1 round 15, request 1: "fix the spelling without changing anything
/// else" ran on the fast slot's 20B model at low thinking, which changed a
/// URL or an identifier in five runs of six, and the guide gave a prompt
/// exactly one model. The three slots are the person's; the operation says
/// which weight of work it is.
enum GizmoPromptModelTier: String, CaseIterable, Sendable {
    case fast, standard, deep

    static let configKey = "model"
    static let names = allCases.map(\.rawValue).joined(separator: ", ")

    var scope: ModelUseScope {
        switch self {
        case .fast: .fast
        case .standard: .standard
        case .deep: .deep
        }
    }

    /// settings_inspect's cell for the slot's model.
    var settingsKey: String { rawValue + "Model" }
    /// The slot's name on the Settings › Models page.
    var pageName: String { rawValue.capitalized }

    /// The operation's slot, fast when it names none. A value staging would
    /// refuse runs as fast rather than not at all.
    static func tier(of operation: GizmoOperationV2) -> GizmoPromptModelTier {
        operation.execution.config[configKey]?.stringValue.flatMap(GizmoPromptModelTier.init(rawValue:)) ?? .fast
    }
}

/// The model a slot holds: its id, its name for a diagnostic, whether it
/// can see an image, and the slot's thinking level, as the Models page
/// pairs them.
struct GizmoPromptModel: Equatable, Sendable {
    let id: String
    let name: String
    let seesImages: Bool
    let thinking: ThinkingLevel
    /// The context its requests are budgeted on, in tokens (`LLMModel.contextWindow`).
    var contextTokens: Int = GizmoPromptExecutor.defaultContextTokens
}

/// What a prompt run ran on, for its reply: the slot the operation named
/// and the model that slot held when the run started. tester1 round 16
/// N11: standard and deep answered one instruction differently, and
/// neither the run nor the reply said which model each was, so the agent
/// read Ollama's loaded model to find out.
struct GizmoPromptRunModel: Equatable, Sendable {
    let slot: GizmoPromptModelTier
    let model: GizmoPromptModel?

    /// {slot, id, thinking, contextTokens}; the slot alone where no model is
    /// configured. contextTokens is what an input was cut to fit, so an agent
    /// can see why a page came back summarized from its start.
    var value: GizmoValueV2 {
        var record: [String: GizmoValueV2] = ["slot": .string(slot.rawValue)]
        if let model {
            record["id"] = .string(model.id)
            record["thinking"] = .string(model.thinking.rawValue)
            record["contextTokens"] = .number(Double(model.contextTokens))
        }
        return .object(record)
    }
}

/// An input cut to the model's context: which one, and how much was sent of
/// how much, for the prompt (where the cut is) and for the reply (that
/// there was one).
struct GizmoPromptTruncation: Equatable, Sendable {
    /// The cut text's name: the port's (text), or the field's inside a
    /// record (page.text). nil when no one text was the input that did not
    /// fit and the prompt was cut as a whole.
    let name: String?
    let sent: Int
    let total: Int
    let contextTokens: Int

    private static func count(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "en_US"))) }
    private var input: String { name.map { "input \"\($0)\"" } ?? "the input" }

    /// The line the prompt ends with, so the model reads a text that stops
    /// short, not one that ends there, and can say so.
    var marker: String {
        "[Gizmate cut \(input) here: the first \(Self.count(sent)) characters of \(Self.count(total)) were sent; the rest did not fit the model's context.]"
    }

    /// The reply's warning.
    var warning: String {
        let others = name == nil ? "" : "every other input was sent whole, ahead of it, and "
        return "\(input) truncated to \(Self.count(sent)) characters of \(Self.count(total)): the rest did not fit the model's context of \(Self.count(contextTokens)) tokens (\(GizmoPromptExecutor.charactersPerToken) characters a token, a quarter kept for the answer); \(others)the prompt ends with a line saying where the cut is."
    }
}

@MainActor
enum GizmoPromptExecutor {
    /// The budget for a model whose context nobody stated: Ollama's default.
    nonisolated static let defaultContextTokens = 32_768
    /// Characters a token, for the budget: under the four of English prose,
    /// since Korean and code run denser, and a cut too short costs a tail
    /// while one too long costs the instruction (Ollama drops the start of
    /// an over-long prompt, the system prompt first).
    nonisolated static let charactersPerToken = 3
    /// The share of the context kept for the answer and the model's own
    /// scaffolding; the rest is for the prompt.
    nonisolated static let answerShare = 0.25

    /// The characters a prompt may hold within the model's context beside
    /// `beside` (the system prompt, and the other inputs when one text is
    /// cut apart from them), a quarter of the context kept for the answer.
    nonisolated static func budget(beside: String, contextTokens: Int) -> Int {
        Int(Double(contextTokens) * (1 - answerShare)) * charactersPerToken - beside.count
    }

    /// The inputs as the model reads them, cut to what its context holds
    /// beside the system prompt and room for its answer; whole when they
    /// fit. tester1 round 19 N1: a 151,037-character page sent whole to a
    /// 32K slot failed with the model's raw tool-call text on one slot and,
    /// on the other, came back as an essay with no heading and no link, the
    /// instruction gone with the start of the prompt.
    ///
    /// What is cut is the longest text among the inputs, and only it: a
    /// frontWindow record's text runs to 200,000 characters while its title
    /// and url are a line each, and a prefix of the whole encoded record,
    /// keys sorted, ended inside text and never reached them, so the model
    /// wrote "[No URL provided]" (round 20 N5). Every other input goes first
    /// and whole, the cut text last under its name (page.text) with a
    /// pointer where it was, and the prompt ends with a line saying where
    /// the cut is. Only when the other inputs alone overflow the context is
    /// the prompt cut as a whole.
    nonisolated static func fit(inputs: [String: GizmoValueV2], ports: [GizmoPortV2], plainText: Bool,
                                systemPrompt: String, contextTokens: Int) -> (prompt: String, truncation: GizmoPromptTruncation?) {
        // A text answer is asked for with text: inputs sent as a JSON object
        // came back as one ({"source": "…"}) four times out of four (tester1
        // N3). Structured outputs keep the JSON presentation, since the model
        // answers in JSON there anyway.
        func render(_ inputs: [String: GizmoValueV2]) -> String {
            plainText ? plainPrompt(inputs, ports: ports) : ((try? GizmoValueV2(encoding: inputs))?.platformText ?? "")
        }
        let whole = render(inputs)
        let budget = budget(beside: systemPrompt, contextTokens: contextTokens)
        guard whole.count > budget else { return (whole, nil) }
        let root = GizmoValueV2.object(inputs)
        guard let longest = longestText(in: root) else { return fit(whole, name: nil, beside: systemPrompt, contextTokens: contextTokens) }
        let name = longest.path.joined(separator: ".")
        var head = ""
        if whole != longest.text {
            let rest = (try? GizmoValuePath.setting(root, path: longest.path, to: .string("(see \(name) below)")))?.objectValue.map(render) ?? whole
            head = rest + "\n\n" + name + ":\n"
        }
        guard head.count < budget else { return fit(whole, name: nil, beside: systemPrompt, contextTokens: contextTokens) }
        let cut = fit(longest.text, name: name, beside: systemPrompt + head, contextTokens: contextTokens)
        return (head + cut.prompt, cut.truncation)
    }

    /// One text, cut to what the model's context holds beside `beside`. A
    /// cut ends at a word or a line when one is near, and the text ends
    /// with the line saying where the cut is.
    nonisolated static func fit(_ input: String, name: String?, beside: String, contextTokens: Int) -> (prompt: String, truncation: GizmoPromptTruncation?) {
        let budget = budget(beside: beside, contextTokens: contextTokens)
        guard input.count > budget else { return (input, nil) }
        var kept = String(input.prefix(max(budget - 200, 0)))
        if let boundary = kept.lastIndex(where: \.isWhitespace), kept.distance(from: boundary, to: kept.endIndex) < 400 {
            kept = String(kept[..<boundary])
        }
        let truncation = GizmoPromptTruncation(name: name, sent: kept.count, total: input.count, contextTokens: contextTokens)
        return (kept + "\n\n" + truncation.marker, truncation)
    }

    /// The longest string anywhere in the inputs, with its path: a text
    /// port's value ([text]) or a field of a record ([page, text]).
    nonisolated static func longestText(in value: GizmoValueV2, path: [String] = []) -> (path: [String], text: String)? {
        let candidates: [(path: [String], text: String)]
        switch value {
        case .string(let text): return (path, text)
        case .object(let object): candidates = object.compactMap { longestText(in: $0.value, path: path + [$0.key]) }
        case .array(let items): candidates = items.enumerated().compactMap { longestText(in: $0.element, path: path + [String($0.offset)]) }
        default: return nil
        }
        return candidates.max { $0.text.count < $1.text.count }
    }

    static func execute(_ context: GizmoExecutionContext, backend: any LLMBackend, thinking: ThinkingLevel,
                        contextTokens: Int = defaultContextTokens,
                        now: Date = Date(), timeZone: TimeZone = .autoupdatingCurrent,
                        onPartial: @escaping (String) -> Void = { _ in }) async throws -> GizmoExecutionResult {
        let execution = context.operation.execution
        let instruction: String
        if let text = execution.instruction { instruction = text }
        else if let entry = execution.entry { instruction = try String(contentsOf: context.package.file(entry), encoding: .utf8) }
        else { throw GizmoPlatformError.execution("This prompt has no instruction.") }
        let outputs = context.operation.outputs
        let plainText = outputs.count == 1 && !outputs[0].multiple && [.text, .markdown].contains(outputs[0].type)
        let contract = plainText ? "Return only the requested text." : Self.contract(outputs)
        let images = try GizmoImageInputs.collect(inputs: context.inputs, ports: context.operation.inputs,
            roots: context.scope.fileRoots).map(\.input)
        // A model knows the date only when its chat template says so, and
        // none says the weekday: "next Friday" landed on a Wednesday, and
        // delivery calendar would have written it (tester1 round 11 N1).
        // Told the weekday, a 20B model still counted to "on Monday" wrong
        // nine times in thirteen (round 13 N1), so the days are listed.
        let systemPrompt = dateTable(now, in: timeZone) + "\n\n" + instruction + "\n\n" + contract
        // Never sent whole past the context: the longest text is cut to fit,
        // the other inputs go whole ahead of it, and the cut is named in the
        // prompt and in the reply (tester1 round 19 N1, round 20 N5).
        let (userPrompt, truncation) = Self.fit(inputs: context.inputs, ports: context.operation.inputs, plainText: plainText,
                                                systemPrompt: systemPrompt, contextTokens: contextTokens)
        func made(_ outputs: [String: GizmoValueV2]) -> GizmoExecutionResult {
            .init(outputs: outputs, warnings: truncation.map { [$0.warning] } ?? [])
        }
        let response = try await backend.complete(systemPrompt: systemPrompt,
            userPrompt: userPrompt, images: images, thinkingLevel: thinking, onPartial: onPartial)
        try Task.checkCancellation()
        if plainText {
            // A model that still wrapped the text in a one-key object is
            // unwrapped; the port carries the text, never a JSON string of it.
            let json = Self.unfenced(response)
            if json.hasPrefix("{"), let data = json.data(using: .utf8),
               let object = try? JSONDecoder().decode([String: GizmoValueV2].self, from: data),
               object.count == 1, let text = object.values.first?.stringValue {
                return made([outputs[0].name: .string(text)])
            }
            return made([outputs[0].name: .string(response)])
        }
        // An answer that is not the declared object is asked for once more,
        // with what was wrong with it: a single record output came back as
        // the contract's own port declarations most runs (tester1 round 10 N1).
        let first: String
        do { return made(try Self.outputs(in: response, declared: outputs)) }
        catch let error as Rejection { first = error.reason }
        let retry = userPrompt + "\n\nYour previous answer was rejected: \(first). Answer again with only the JSON object."
        let second = try await backend.complete(systemPrompt: systemPrompt,
            userPrompt: retry, images: images, thinkingLevel: thinking, onPartial: onPartial)
        try Task.checkCancellation()
        do { return made(try Self.outputs(in: second, declared: outputs)) }
        catch let error as Rejection {
            // Which outputs were asked for and what came back, not "the data
            // couldn't be read" (tester1 round 8 N5).
            let json = Self.unfenced(second)
            let preview = json.count > 300 ? String(json.prefix(300)) + "…" : json
            throw GizmoPlatformError.execution("The prompt was asked twice for one JSON object \(Self.shape(outputs)) and did not return one; the second answer \(error.reason): \"\(preview)\". Say in the instruction what each output holds, or choose a model that follows it better in Settings › Models › Fast, and run it again.")
        }
    }

    /// The current local date, weekday, time and time zone, then today and
    /// the next seven days each with its weekday, in one format whatever the
    /// person's locale. No instruction an agent writes can supply the
    /// weekday, and a model told only today's still had to count to "next
    /// Friday": here a relative day is a lookup, and every weekday is in
    /// the table exactly once (today's twice, today and a week on). "Next
    /// Friday" was still read two ways, the first Friday or the one a week
    /// later, and the second is not in the table (tester1 round 14 R1), so
    /// the header says which it means. Handed a table, a model also wrote
    /// "(2026-09-22)" after a "next Tuesday" in an email that asked for no
    /// dates (round 15 N3), so the header says the table resolves a date
    /// the person wrote and never adds one. Told that "next" means the
    /// first such day after today, the fast model still wrote a Wednesday
    /// for "next Friday" half the time and called it Friday (round 21), so
    /// no rule is left for it to apply: the second line names the date
    /// each "next <weekday>" and "this <weekday>" means, computed here
    /// under one rule (the first such day after today), and the answer is
    /// a copy.
    static func dateTable(_ now: Date, in zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "EEEE, yyyy-MM-dd HH:mm"
        let offset = zone.secondsFromGMT(for: now)
        let utc = String(format: "UTC%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 3600, abs(offset) % 3600 / 60)
        let header = "The current date and time is \(formatter.string(from: now)) (\(zone.identifier), \(utc)). It and the lines below are context for resolving a date the person wrote, never something to add: put a date, weekday or time in an answer only where the input names one or the instruction asks for one, and leave a relative day as the person wrote it (\"next Tuesday\", without its date) unless the instruction asks for the date."
        // Days are added on the calendar, not as 86400 s, so a table across
        // a daylight-saving change still lists eight consecutive dates.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let days = (0...7).map { ahead in
            calendar.date(byAdding: .day, value: ahead, to: now) ?? now.addingTimeInterval(TimeInterval(ahead) * 86400)
        }
        let weekday = DateFormatter()
        weekday.locale = formatter.locale
        weekday.timeZone = zone
        weekday.dateFormat = "EEEE"
        formatter.dateFormat = "yyyy-MM-dd"
        // Tomorrow through today's weekday a week on: each weekday once,
        // the first such day after today, whichever word is before it.
        let pairs = days.dropFirst().map { date in
            let name = weekday.string(from: date), day = formatter.string(from: date)
            return "next \(name) = \(day), this \(name) = \(day)"
        }
        let lookup = "A weekday the person names, after \"next\", \"this\", \"on\" or alone, means the first such day after today, one rule for every wording, and this is the date each one means; copy it from here, never count or reason: " + pairs.joined(separator: "; ") + "."
        let intro = "Resolve \"today\", \"tomorrow\" and any other relative day by looking it up in this table of today and the next seven days, never by counting:"
        formatter.dateFormat = "yyyy-MM-dd EEEE"
        let rows = days.enumerated().map { ahead, date -> String in
            let label = ahead == 0 ? " (today)" : ahead == 1 ? " (tomorrow)" : ""
            return formatter.string(from: date) + label
        }
        return ([header, lookup, intro] + rows).joined(separator: "\n")
    }

    private struct Rejection: Error { let reason: String }

    /// The object the model returns, as a shape rather than as the ports:
    /// the encoded port array (acquisition, retain, required) was itself a
    /// valid-looking JSON answer, and a model copied it (tester1 round 10 N1).
    static func contract(_ outputs: [GizmoPortV2]) -> String {
        "Answer with one JSON object and no surrounding prose. This is its shape, not its content: replace each <…> with the value the instruction asks for.\n```\n\(shape(outputs))\n```"
    }

    static func shape(_ outputs: [GizmoPortV2]) -> String {
        "{" + outputs.map { port in
            var value = placeholder(port)
            if port.multiple { value = "[\(value), …]" }
            return "\"\(port.name)\": \(value)" + (port.required ? "" : " (optional)")
        }.joined(separator: ", ") + "}"
    }

    private static func placeholder(_ port: GizmoPortV2) -> String {
        switch port.type {
        case .text: return "<string>"
        case .markdown: return "<markdown string>"
        case .number: return "<number>"
        case .boolean: return "<true or false>"
        case .record:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            guard let schema = port.schema, let data = try? encoder.encode(schema) else { return "<object>" }
            return "<object matching the JSON schema \(String(decoding: data, as: UTF8.self))>"
        case .annotations: return annotationsPlaceholder
        default: return "<\(port.type.rawValue)>"
        }
    }

    /// Marks over the attached image, in the shapes the annotations view and
    /// delivery annotate draw, with the aiming rules Ask learned: the
    /// agent's instruction says what to point at, never how to write a mark.
    static let annotationsPlaceholder = #"<array of at most 12 marks over the attached image, [] when nothing on it should be pointed at. Each is {"id": "1", "kind": "ellipse", "geometry": {"x": <left>, "y": <top>, "width": <w>, "height": <h>}} or kind "rectangle" the same way, {"id": "2", "kind": "arrow", "geometry": {"fromX": …, "fromY": …, "toX": …, "toY": …}} pointing at toX, toY, or {"id": "3", "kind": "label", "geometry": {"x": …, "y": …}, "label": "<five words or fewer>"}; any mark may add "data": {"color": "green"} (green, red, blue, yellow, orange, purple, pink or cyan; green when absent). Every coordinate is a fraction from 0 to 1 of the image, x from its left edge and y from its top edge. Put a shape on the visible bounds of the control itself, centred on its glyph, never on the top-left of its text, which in a list sits inside the row above; skip a mark whose place you are unsure of rather than guess, and number the steps with labels when there are several>"#

    /// The reply's outputs, checked against the declared ports the way the
    /// platform checks them after the run, so a bad answer is retried here
    /// rather than failing there.
    private static func outputs(in response: String, declared: [GizmoPortV2]) throws -> [String: GizmoValueV2] {
        guard let value = try? JSONDecoder().decode(GizmoValueV2.self, from: Data(unfenced(response).utf8)) else {
            throw Rejection(reason: "was not JSON")
        }
        guard let object = value.objectValue else {
            throw Rejection(reason: "was \(value.kindName), not one object keyed by output name")
        }
        let names = declared.map(\.name)
        if let undeclared = object.keys.sorted().first(where: { !names.contains($0) }) {
            throw Rejection(reason: "has \"\(undeclared)\", which is not an output; the object's keys are \(names.map { "\"\($0)\"" }.joined(separator: ", "))")
        }
        for port in declared {
            guard let value = object[port.name] else {
                if port.required { throw Rejection(reason: "has no \"\(port.name)\"") }
                continue
            }
            do { try value.validate(as: port.type, multiple: port.multiple, schema: port.schema) }
            catch let error as GizmoProtocolErrorV2 {
                throw Rejection(reason: "has \"\(port.name)\(error.path.dropFirst())\" that is wrong: \(error.message)")
            }
        }
        return object
    }

    private static func unfenced(_ response: String) -> String {
        var json = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), json.hasSuffix("```"), let newline = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: newline)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return json
    }

    /// One text input is the message itself; several are labelled sections.
    /// Non-text values are shown as JSON under their name. An image is
    /// attached to the request, so its section says so rather than
    /// handing the model a path in Gizmate's storage to read out.
    nonisolated static func plainPrompt(_ inputs: [String: GizmoValueV2], ports: [GizmoPortV2]) -> String {
        let ordered = ports.compactMap { port in inputs[port.name].map { (port, $0) } }
        let texts = ordered.filter { $0.0.type != .image }
        if ordered.count == 1, let text = ordered[0].1.stringValue { return text }
        if texts.isEmpty, !ordered.isEmpty { return "The image is attached." }
        return ordered.map { port, value in
            "\(port.name):\n" + (port.type == .image ? "(attached image)" : value.stringValue ?? value.platformText)
        }.joined(separator: "\n\n")
    }
}
