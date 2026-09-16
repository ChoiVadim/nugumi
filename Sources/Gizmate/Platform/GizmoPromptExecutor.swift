import Foundation
import GizmateToolAgentCore

@MainActor
enum GizmoPromptExecutor {
    static func execute(_ context: GizmoExecutionContext, backend: any LLMBackend,
                        thinking: ThinkingLevel, onPartial: @escaping (String) -> Void = { _ in }) async throws -> GizmoExecutionResult {
        let execution = context.operation.execution
        let instruction: String
        if let text = execution.instruction { instruction = text }
        else if let entry = execution.entry { instruction = try String(contentsOf: context.package.file(entry), encoding: .utf8) }
        else { throw GizmoPlatformError.execution("This prompt has no instruction.") }
        let outputs = context.operation.outputs
        let plainText = outputs.count == 1 && !outputs[0].multiple && [.text, .markdown].contains(outputs[0].type)
        let contract = plainText ? "Return only the requested text." :
            "Return one JSON object keyed by output name, with no surrounding prose. Output contract:\n" + (try GizmoValueV2(encoding: outputs)).platformText
        let images = try GizmoImageInputs.collect(inputs: context.inputs, ports: context.operation.inputs,
            roots: context.scope.fileRoots).map(\.input)
        // A text answer is asked for with text: inputs sent as a JSON object
        // came back as one ({"source": "…"}) four times out of four (tester1
        // N3). Structured outputs keep the JSON presentation, since the model
        // answers in JSON there anyway.
        let userPrompt = plainText ? Self.plainPrompt(context.inputs, ports: context.operation.inputs)
            : try GizmoValueV2(encoding: context.inputs).platformText
        let response = try await backend.complete(systemPrompt: instruction + "\n\n" + contract,
            userPrompt: userPrompt, images: images, thinkingLevel: thinking, onPartial: onPartial)
        try Task.checkCancellation()
        var json = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), json.hasSuffix("```"), let newline = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: newline)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if plainText {
            // A model that still wrapped the text in a one-key object is
            // unwrapped; the port carries the text, never a JSON string of it.
            if json.hasPrefix("{"), let data = json.data(using: .utf8),
               let object = try? JSONDecoder().decode([String: GizmoValueV2].self, from: data),
               object.count == 1, let text = object.values.first?.stringValue {
                return .init(outputs: [outputs[0].name: .string(text)])
            }
            return .init(outputs: [outputs[0].name: .string(response)])
        }
        do {
            let values = try JSONDecoder().decode([String: GizmoValueV2].self, from: Data(json.utf8))
            return .init(outputs: values)
        } catch {
            // Which outputs were asked for and what came back, not "the data
            // couldn't be read" (tester1 round 8 N5).
            let names = outputs.map { "\($0.name) (\($0.type.rawValue)\($0.multiple ? ", multiple" : ""))" }.joined(separator: ", ")
            let preview = json.count > 300 ? String(json.prefix(300)) + "…" : json
            throw GizmoPlatformError.execution("The prompt was asked for one JSON object with \(names) and did not return one; it returned \"\(preview)\". Spell that object in the instruction, for example {\(outputs.map { "\"\($0.name)\": …" }.joined(separator: ", "))}, and run it again.")
        }
    }

    /// One text input is the message itself; several are labelled sections.
    /// Non-text values are shown as JSON under their name. An image is
    /// attached to the request, so its section says so rather than
    /// handing the model a path in Gizmate's storage to read out.
    static func plainPrompt(_ inputs: [String: GizmoValueV2], ports: [GizmoPortV2]) -> String {
        let ordered = ports.compactMap { port in inputs[port.name].map { (port, $0) } }
        let texts = ordered.filter { $0.0.type != .image }
        if ordered.count == 1, let text = ordered[0].1.stringValue { return text }
        if texts.isEmpty, !ordered.isEmpty { return "The image is attached." }
        return ordered.map { port, value in
            "\(port.name):\n" + (port.type == .image ? "(attached image)" : value.stringValue ?? value.platformText)
        }.joined(separator: "\n\n")
    }
}
