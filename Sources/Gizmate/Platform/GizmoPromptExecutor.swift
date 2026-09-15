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
        var images: [ImageInput] = []
        for port in context.operation.inputs where port.type == .image {
            guard let value = context.inputs[port.name] else { continue }
            for image in port.multiple ? value.arrayValue ?? [] : [value] {
                guard let path = image["path"]?.stringValue else { continue }
                let file = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: context.scope.fileRoots, maximumBytes: 32 * 1024 * 1024)
                images.append(ImageInput(data: try Data(contentsOf: file), mediaType: image["mediaType"]?.stringValue ?? "image/png"))
            }
        }
        let userPrompt = try GizmoValueV2(encoding: context.inputs).platformText
        let response = try await backend.complete(systemPrompt: instruction + "\n\n" + contract,
            userPrompt: userPrompt, images: images, thinkingLevel: thinking, onPartial: onPartial)
        try Task.checkCancellation()
        if plainText { return .init(outputs: [outputs[0].name: .string(response)]) }
        var json = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), json.hasSuffix("```"), let newline = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: newline)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            let values = try JSONDecoder().decode([String: GizmoValueV2].self, from: Data(json.utf8))
            return .init(outputs: values)
        } catch { throw GizmoPlatformError.execution("The prompt returned invalid structured outputs.\n" + error.localizedDescription) }
    }
}
