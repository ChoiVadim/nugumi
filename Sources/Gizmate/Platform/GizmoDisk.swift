import CryptoKit
import Foundation

/// Filesystem primitives shared by packages, results and app state. All callers
/// pass their root explicitly so a preview can never fall back to user data.
enum GizmoDisk {
    static func key(_ identity: String) -> String {
        SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(value).write(to: url, options: .atomic)
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    static func ensure(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func contained(_ file: URL, in root: URL) -> Bool {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let path = file.resolvingSymlinksInPath().standardizedFileURL.path
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    static func packageFile(_ path: String, under root: URL) throws -> URL {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.contains("\\"), !path.contains("\0"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw GizmoPlatformError.invalidPackagePath(path)
        }
        var file = root.resolvingSymlinksInPath().standardizedFileURL
        for component in components {
            file.appendPathComponent(String(component))
            if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                throw GizmoPlatformError.invalidPackagePath(path)
            }
        }
        guard contained(file, in: root) else { throw GizmoPlatformError.invalidPackagePath(path) }
        return file
    }

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    /// A file value's file, or, for a port that takes one, its folder. A
    /// folder enters a run as itself, so it has no size limit to meet: a
    /// folder the person selected could not be a value at all, and the
    /// refusal called it unreadable (tester1 round 12, N5).
    static func fileOrFolder(_ url: URL, within roots: [URL], allowsFolder: Bool) throws -> URL {
        guard allowsFolder, isFolder(url) else { return try regularFile(url, within: roots) }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard roots.contains(where: { contained(resolved, in: $0) }) else { throw GizmoPlatformError.fileOutsideRun }
        return resolved
    }

    static func regularFile(_ url: URL, within roots: [URL], maximumBytes: Int = 256 * 1024 * 1024) throws -> URL {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard roots.contains(where: { contained(resolved, in: $0) }) else {
            throw GizmoPlatformError.fileOutsideRun
        }
        let values = try resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw GizmoPlatformError.fileNotRegular }
        guard (values.fileSize ?? Int.max) <= maximumBytes else { throw GizmoPlatformError.fileTooLarge }
        return resolved
    }
}

enum GizmoPlatformError: LocalizedError, Equatable {
    case invalidPackagePath(String)
    case missingPackage(String)
    case unavailable(String, reason: String)
    case missingDraft(String)
    case draftConsumed(String, gizmoID: String, revision: String)
    case draftOfAnotherGizmo(String, gizmoID: String)
    case missingInput(String)
    case incompatibleInput(String)
    case immutableRevision
    case fileOutsideRun
    case fileNotRegular
    case fileTooLarge
    case staleState
    case staleStateRevision(expected: Int, actual: Int)
    case stateNotWritten(read: Int, current: Int)
    case stateShape(path: String, expected: String, found: String)
    case permissionRequired(String)
    case unsupportedCapability(String)
    case cancelled
    case execution(String)

    var errorDescription: String? {
        switch self {
        case .invalidPackagePath(let path): return "\"\(path)\" is not a safe relative package path: no leading slash, no \"..\", no symlinks, and not a reserved name."
        case .missingPackage(let id): return "No gizmo \(id) exists. gizmos_list names the installed ones."
        case .unavailable(let id, let reason): return "\(id) is unavailable: \(reason)"
        case .missingDraft(let id): return "Draft \(id) is not staged. Activation consumes a draft; call gizmos_stage for a new one."
        case .draftConsumed(let id, let gizmoID, let revision): return "Draft \(id) was already activated as \(gizmoID) revision \"\(revision)\". Call gizmos_inspect to see it, or gizmos_stage to change it."
        case .draftOfAnotherGizmo(let id, let gizmoID): return "Draft \(id) belongs to \(gizmoID). Call gizmos_run again with gizmoID \(gizmoID)."
        case .missingInput(let name): return "Choose a value for \(name)."
        case .incompatibleInput(let name): return "The value for \(name) has an incompatible type."
        case .immutableRevision: return "This revision already exists with different contents. Create a new revision."
        case .fileOutsideRun: return "The result file is outside this run's allowed files."
        case .fileNotRegular: return "The result must be a regular file."
        case .fileTooLarge: return "The result file exceeds the size limit."
        case .staleState: return "This item changed while the operation was running. The result was kept in its run history."
        case .staleStateRevision(let expected, let actual): return "The state is at revision \(actual), not \(expected)."
        case .stateNotWritten(let read, let current): return "The app's state moved to revision \(current) while this operation ran on revision \(read): state not written. Run it again; a run reads the current state when it starts."
        case .stateShape(let path, let expected, let found): return "\(path): Expected \(expected) but found \(found)."
        case .permissionRequired(let capability): return "Allow \(capability) before running this operation."
        case .unsupportedCapability(let name): return "This version of Gizmate does not provide \(name)."
        case .cancelled: return "Stopped."
        case .execution(let message): return message
        }
    }
}
