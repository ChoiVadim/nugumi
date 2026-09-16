import Foundation
import GizmateToolAgentCore

public struct AgentCoreAttachment: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var artifactID: String?
    public var artifactReference: GizmoArtifactReferenceV2?
    public var gizmoID: String?
    public var mimeType: String?
    public var dataBase64: String?
    public init(id: String = UUID().uuidString, name: String, artifactID: String? = nil, mimeType: String? = nil, dataBase64: String? = nil, artifactReference: GizmoArtifactReferenceV2? = nil, gizmoID: String? = nil) {
        self.id = id; self.name = name; self.artifactID = artifactID; self.mimeType = mimeType; self.dataBase64 = dataBase64; self.artifactReference = artifactReference; self.gizmoID = gizmoID
    }
}
public struct AgentCoreMessage: Codable, Equatable, Identifiable {
    public var id: String = UUID().uuidString
    public var role: String
    public var text: String
    public var attachments: [AgentCoreAttachment] = []
}
public struct AgentCoreToolEvent: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var status: String
    public var result: GizmoValueV2?
}
public struct AgentCoreQuestionItem: Equatable, Identifiable {
    public var id: String { question }
    public var question: String
    public var options: [String]
    public init(question: String, options: [String]) {
        self.question = question
        self.options = options
    }
}
public struct AgentCoreQuestion: Equatable, Identifiable {
    public static let decideAnswer = "Use your best judgment and continue."
    public var id: String
    public var items: [AgentCoreQuestionItem]
    public internal(set) var answers: [String] = []
    public var current: AgentCoreQuestionItem? { items.dropFirst(answers.count).first }
    /// Keeps existing non-home permission presenters source-compatible while
    /// cards migrate to the structured question items.
    public var questions: [String] { items.map(\.question) }
    public init(id: String, items: [AgentCoreQuestionItem]) {
        self.id = id
        self.items = items
    }
}
public struct AgentCoreDraft: Codable, Equatable, Identifiable {
    public var id: String
    public var value: GizmoValueV2
}
public enum AgentCoreError: LocalizedError {
    case failure(String)
    public var errorDescription: String? { if case .failure(let text) = self { return text }; return nil }
}

/// Stable chronological references; the referenced model carries its latest content.
public struct AgentCoreTimelineItem: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable { case message, tool, draft }
    public var id: String
    public var kind: Kind
    public var referenceID: String
    public init(kind: Kind, referenceID: String) {
        self.id = kind.rawValue + ":" + referenceID
        self.kind = kind
        self.referenceID = referenceID
    }
}
