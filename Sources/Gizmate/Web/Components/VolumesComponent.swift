import AppKit
import DiskArbitration

/// `gizmate.volumes`: the disks this Mac has mounted, how full they are, and
/// ejecting one. Mounts and ejects arrive as `system.on('volumeMounted')`.
enum VolumesComponent: WebGizmoComponent {
    static let namespace = "volumes"

    static let js = """
        volumes: {
          list: () => post('volumes.list'),
          eject: (path) => post('volumes.eject', { path: String(path) }),
        },
    """

    static let docs = """
    // Disks
    volumes.list(): Promise<{name, path, total, available, internal, ejectable, image, root}[]>
        // bytes; available is the free space Finder shows; image: a mounted .dmg; root: the startup disk
    volumes.eject(path)                           // unmounts and ejects a disk or disk image; rejects if a file on it is open
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "list":
            return await Task.detached { list() }.value
        case "eject":
            let url = URL(fileURLWithPath: (call.string("path") as NSString).expandingTildeInPath)
            guard list().contains(where: { $0["path"] as? String == url.path }) else {
                throw WebGizmo.Problem("volumes.eject: \(url.path) is not a mounted disk; take paths from volumes.list()")
            }
            guard call.acts("eject \(url.path)") else { return true }
            try await Task.detached { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }.value
            return true
        default:
            throw call.unknown()
        }
    }

    nonisolated private static func list() -> [[String: Any]] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey, .volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRootFileSystemKey]
        let session = DASessionCreate(kCFAllocatorDefault)
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []).compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            var image = false
            if let session, let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
               let description = DADiskCopyDescription(disk) as? [CFString: Any] {
                image = description[kDADiskDescriptionDeviceModelKey] as? String == "Disk Image"
            }
            let available = values.volumeAvailableCapacityForImportantUsage.map(Int.init) ?? values.volumeAvailableCapacity ?? 0
            return ["name": values.volumeLocalizedName ?? url.lastPathComponent, "path": url.path,
                    "total": values.volumeTotalCapacity ?? 0, "available": available,
                    "internal": values.volumeIsInternal ?? false, "ejectable": values.volumeIsEjectable ?? false,
                    "image": image, "root": values.volumeIsRootFileSystem ?? false]
        }
    }
}
