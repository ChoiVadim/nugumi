import Foundation

/// One Ring slot: nothing, a gizmo, or a folder of more slots.
///
/// On the wire and on disk it is `{"kind":"empty"}`, `{"kind":"gizmo","id":…}`
/// or `{"kind":"folder","id":…}` — the shape `MCPToolCatalog.ringItem`
/// documents and `setRingSlot.item` has always taken. `upsertFolder.folder.slots`
/// used to go through the synthesized `Codable` instead, which reads
/// `{"gizmo":{"_0":…}}` and `{"empty":{}}`, so an agent following the schema
/// could not make a folder and the refusal said "Invalid number of keys found"
/// (tester1 N2); `workspace_inspect` handed that same shape back (F8). One
/// codec now serves every place a slot appears. It still reads the synthesized
/// shape, because every workspace file and retained revision written before
/// this holds it — nothing on disk migrates, the next save simply writes the
/// documented one.
enum GizmoWorkspaceRingItem: Codable, Equatable, Sendable {
    case empty
    case gizmo(String)
    case folder(String)

    private enum CodingKeys: String, CodingKey {
        case kind, id
        // The synthesized shape's keys, read only.
        case empty, gizmo, folder
    }

    private enum LegacyPayloadKeys: String, CodingKey { case value = "_0" }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let kind = try container.decodeIfPresent(String.self, forKey: .kind) {
            switch kind {
            case "empty": self = .empty
            case "gizmo": self = .gizmo(try container.decode(String.self, forKey: .id))
            case "folder": self = .folder(try container.decode(String.self, forKey: .id))
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: .kind, in: container,
                    debugDescription: "Expected one of empty, gizmo, folder but found \"\(kind)\""
                )
            }
            return
        }
        if container.contains(.empty) { self = .empty; return }
        if container.contains(.gizmo) {
            self = .gizmo(try container.nestedContainer(keyedBy: LegacyPayloadKeys.self, forKey: .gizmo).decode(String.self, forKey: .value))
            return
        }
        if container.contains(.folder) {
            self = .folder(try container.nestedContainer(keyedBy: LegacyPayloadKeys.self, forKey: .folder).decode(String.self, forKey: .value))
            return
        }
        throw DecodingError.keyNotFound(CodingKeys.kind, .init(
            codingPath: decoder.codingPath,
            debugDescription: "A Ring item is {\"kind\":\"empty\"}, {\"kind\":\"gizmo\",\"id\":…} or {\"kind\":\"folder\",\"id\":…}."
        ))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .empty:
            try container.encode("empty", forKey: .kind)
        case .gizmo(let id):
            try container.encode("gizmo", forKey: .kind)
            try container.encode(id, forKey: .id)
        case .folder(let id):
            try container.encode("folder", forKey: .kind)
            try container.encode(id, forKey: .id)
        }
    }
}

struct GizmoWorkspaceRingFolder: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var icon: String
    var slots: [GizmoWorkspaceRingItem]

    init(id: String, name: String, icon: String, slots: [GizmoWorkspaceRingItem] = []) {
        self.id = id
        self.name = name
        self.icon = icon
        self.slots = slots
    }
}

struct GizmoWorkspaceRing: Codable, Equatable, Sendable {
    var slots: [GizmoWorkspaceRingItem]
    var folders: [GizmoWorkspaceRingFolder]

    init(slots: [GizmoWorkspaceRingItem] = [], folders: [GizmoWorkspaceRingFolder] = []) {
        self.slots = slots
        self.folders = folders
    }
}

enum GizmoWorkspaceEdge: String, Codable, Equatable, Sendable, CaseIterable {
    case top
    case left
    case right
}

enum GizmoWorkspaceDismissal: String, Codable, Equatable, Sendable {
    case pinned
    case autoHide
}

struct GizmoWorkspaceEdges: Codable, Equatable, Sendable {
    var top: [String]
    var left: [String]
    var right: [String]
    var dismissalByGizmo: [String: GizmoWorkspaceDismissal]

    init(
        top: [String] = [],
        left: [String] = [],
        right: [String] = [],
        dismissalByGizmo: [String: GizmoWorkspaceDismissal] = [:]
    ) {
        self.top = top
        self.left = left
        self.right = right
        self.dismissalByGizmo = dismissalByGizmo
    }

    subscript(edge: GizmoWorkspaceEdge) -> [String] {
        get {
            switch edge {
            case .top: top
            case .left: left
            case .right: right
            }
        }
        set {
            switch edge {
            case .top: top = newValue
            case .left: left = newValue
            case .right: right = newValue
            }
        }
    }

    var allGizmoIDs: [String] { top + left + right }
}

struct GizmoWorkspaceShortcut: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Equatable, Sendable {
        case combo
        case doubleTap
        case mouseButton
        case trackpadTap
    }

    var kind: Kind
    var keyCode: UInt32
    var modifiers: UInt
    var keyEquivalent: String
    var keyDisplay: String

    init(kind: Kind, keyCode: UInt32, modifiers: UInt = 0, keyEquivalent: String = "", keyDisplay: String = "") {
        self.kind = kind
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyEquivalent = keyEquivalent
        self.keyDisplay = keyDisplay
    }

    /// `workspace_apply`'s schema requires only kind and keyCode; the rest
    /// default as they do here, so the wire and the type agree.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(Kind.self, forKey: .kind)
        keyCode = try container.decode(UInt32.self, forKey: .keyCode)
        modifiers = try container.decodeIfPresent(UInt.self, forKey: .modifiers) ?? 0
        keyEquivalent = try container.decodeIfPresent(String.self, forKey: .keyEquivalent) ?? ""
        keyDisplay = try container.decodeIfPresent(String.self, forKey: .keyDisplay) ?? ""
    }
}

struct GizmoWorkspaceOverride: Codable, Equatable, Sendable {
    var name: String?
    var icon: String?
    var instruction: String?
    var usesVoice: Bool
    var usesNotes: Bool

    init(name: String? = nil, icon: String? = nil, instruction: String? = nil, usesVoice: Bool = true, usesNotes: Bool = true) {
        self.name = name
        self.icon = icon
        self.instruction = instruction
        self.usesVoice = usesVoice
        self.usesNotes = usesNotes
    }

    /// Every field is optional on the wire, as `workspace_apply`'s schema
    /// says: `{"name": "Short"}` is a whole override, the flags default on.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        icon = try container.decodeIfPresent(String.self, forKey: .icon)
        instruction = try container.decodeIfPresent(String.self, forKey: .instruction)
        usesVoice = try container.decodeIfPresent(Bool.self, forKey: .usesVoice) ?? true
        usesNotes = try container.decodeIfPresent(Bool.self, forKey: .usesNotes) ?? true
    }
}

struct GizmoWorkspaceV1: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var revision: Int
    var ring: GizmoWorkspaceRing
    var edges: GizmoWorkspaceEdges
    var shortcuts: [String: GizmoWorkspaceShortcut]
    var overrides: [String: GizmoWorkspaceOverride]
    var disabledBundledGizmos: [String]

    init(
        schemaVersion: Int = 1,
        revision: Int = 0,
        ring: GizmoWorkspaceRing = .init(),
        edges: GizmoWorkspaceEdges = .init(),
        shortcuts: [String: GizmoWorkspaceShortcut] = [:],
        overrides: [String: GizmoWorkspaceOverride] = [:],
        disabledBundledGizmos: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.revision = revision
        self.ring = ring
        self.edges = edges
        self.shortcuts = shortcuts
        self.overrides = overrides
        self.disabledBundledGizmos = disabledBundledGizmos
    }

    static let empty = GizmoWorkspaceV1()

    /// Whether a person can reach the gizmo: a ring slot, a folder slot or
    /// an edge. Installed and placed are independent, so this is the
    /// question every install-shaped result has to answer.
    func places(_ gizmoID: String) -> Bool {
        onRing(gizmoID) || edges.allGizmoIDs.contains(gizmoID)
    }

    /// A root slot or a slot of any folder.
    func onRing(_ gizmoID: String) -> Bool {
        ring.slots.contains(.gizmo(gizmoID)) || ring.folders.contains { $0.slots.contains(.gizmo(gizmoID)) }
    }
}

enum GizmoWorkspaceOperation: Equatable, Sendable {
    case setRingSlot(path: [String], index: Int, item: GizmoWorkspaceRingItem)
    case upsertFolder(GizmoWorkspaceRingFolder)
    case removeFolder(String)
    case setEdge(edge: GizmoWorkspaceEdge, gizmoIDs: [String])
    case setDismissal(gizmoID: String, dismissal: GizmoWorkspaceDismissal?)
    case setShortcut(gizmoID: String, shortcut: GizmoWorkspaceShortcut?)
    case setOverride(gizmoID: String, override: GizmoWorkspaceOverride?)
    case setBundledEnabled(gizmoID: String, enabled: Bool)
}

enum GizmoWorkspaceError: Error, Equatable, LocalizedError {
    case staleRevision(expected: Int, actual: Int)
    case unsupportedSchemaVersion(Int)
    case invalidRingPath([String], message: String)
    case invalidRingIndex(Int, message: String)
    case missingFolder(String)
    case duplicateFolder(String)
    case duplicateRingPlacement(String)
    case duplicateEdgePlacement(String)
    case multipleTopEdgeResidents
    case dismissalWithoutEdge(String)
    case shortcutCollision(String, String)
    case invalidLayout(String)

    var errorDescription: String? {
        switch self {
        case .staleRevision(let expected, let actual): "The workspace is at revision \(actual), not \(expected)."
        case .unsupportedSchemaVersion: "The workspace uses an unsupported schema version."
        case .invalidRingPath(_, let message), .invalidRingIndex(_, let message): message
        case .missingFolder: "The Ring folder is unavailable."
        case .duplicateFolder: "The Ring contains duplicate folder identifiers."
        case .duplicateRingPlacement: "The Ring contains the same item more than once."
        case .duplicateEdgePlacement: "A gizmo can be placed on only one Edge."
        case .multipleTopEdgeResidents: "The Top Edge can contain only one gizmo."
        case .dismissalWithoutEdge(let id): "\(id) has a dismissal mode but is on no edge; place it with setEdge, or clear it with setDismissal null."
        case .shortcutCollision: "Two gizmos cannot use the same shortcut."
        case .invalidLayout(let message): message
        }
    }
}
