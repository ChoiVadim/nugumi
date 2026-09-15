import Foundation
import GizmateToolAgentCore

public struct AgentCoreAttachment: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var artifactID: String?
    public var mimeType: String?
    public var dataBase64: String?
    public init(id: String = UUID().uuidString, name: String, artifactID: String? = nil, mimeType: String? = nil, dataBase64: String? = nil) {
        self.id = id; self.name = name; self.artifactID = artifactID; self.mimeType = mimeType; self.dataBase64 = dataBase64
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
public struct AgentCoreQuestion: Equatable, Identifiable {
    public var id: String
    public var questions: [String]
}
public struct AgentCoreDraft: Codable, Equatable, Identifiable {
    public var id: String
    public var value: GizmoValueV2
}
public enum AgentCoreError: LocalizedError {
    case failure(String)
    public var errorDescription: String? { if case .failure(let text) = self { return text }; return nil }
}
