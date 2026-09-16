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

    /// A delivery writes the text it delivered to every output it declares.
    static func delivered(_ text: String, context: GizmoExecutionContext) -> GizmoExecutionResult {
        .init(outputs: Dictionary(uniqueKeysWithValues: context.operation.outputs.map { ($0.name, .string(text)) }))
    }

    static func copy(_ context: GizmoExecutionContext, to pasteboard: NSPasteboard = .general) throws -> GizmoExecutionResult {
        let text = try deliveryText(context)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return delivered(text, context: context)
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
