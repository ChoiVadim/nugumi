import AppKit
import Combine

/// `gizmate.notes`: Gizmate's notes, the same store Settings and every
/// prompt's notes context read. Ids are UUID strings; times are milliseconds.
extension WebGizmoBridge {
    static func notesPayload(_ store: NotesStore) -> [String: Any] {
        let notes: [[String: Any]] = store.notes.map { note in
            ["id": note.id.uuidString, "title": note.title, "text": note.text, "tag": note.tagID?.uuidString ?? NSNull(),
             "images": note.images.map { ["id": $0.uuidString, "path": store.imageURL($0).path,
                                          "thumb": NoteImages.thumbnailURL($0).path] },
             "created": note.createdAt.timeIntervalSince1970 * 1000, "updated": note.updatedAt.timeIntervalSince1970 * 1000]
        }
        let tags: [[String: Any]] = store.tags.map { ["id": $0.id.uuidString, "name": $0.name, "symbol": $0.symbol ?? "tag"] }
        return ["notes": notes, "tags": tags]
    }

    /// nil when `method` is not a notes call.
    func notesCall(_ method: String, _ a: [String: Any], store: NotesStore, preview: Bool) throws -> Any?? {
        func uuid(_ key: String) throws -> UUID {
            guard let raw = a[key] as? String, let id = UUID(uuidString: raw) else { throw WebGizmo.Problem("\(method): \(key) is not a note or tag id") }
            return id
        }
        func optionalTag() throws -> UUID?? {
            guard a.keys.contains("tag") else { return nil }       // leave alone
            if a["tag"] is NSNull { return .some(nil) }             // clear
            return .some(try uuid("tag"))
        }
        let writes: Set<String> = ["notes.add", "notes.update", "notes.delete", "notes.move", "notes.attach", "notes.removeImage",
                                   "notes.addTag", "notes.updateTag", "notes.deleteTag"]
        if preview, writes.contains(method) { return .some("preview") }
        switch method {
        case "notes.list":
            return .some(Self.notesPayload(store))
        case "notes.add":
            let tag = try optionalTag()
            return .some(store.add(title: a["title"] as? String ?? "", text: a["text"] as? String ?? "", tagID: tag ?? nil).id.uuidString)
        case "notes.update":
            store.update(try uuid("id"), title: a["title"] as? String, text: a["text"] as? String, tagID: try optionalTag())
            return .some(true)
        case "notes.delete":
            store.delete(try uuid("id"))
            return .some(true)
        case "notes.move":
            store.move(try uuid("id"), toPositionOf: try uuid("to"))
            return .some(true)
        case "notes.attach":
            let pictures = (a["paths"] as? [String] ?? []).compactMap { ChatImage(contentsOf: URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)) }
            guard !pictures.isEmpty else { throw WebGizmo.Problem("notes.attach: none of those files is a picture") }
            store.attach(pictures, to: try uuid("id"))
            return .some(pictures.count)
        case "notes.removeImage":
            store.removeImage(try uuid("image"), from: try uuid("id"))
            return .some(true)
        case "notes.addTag":
            return .some(store.addTag(named: a["name"] as? String ?? "Tag", symbol: a["symbol"] as? String).id.uuidString)
        case "notes.updateTag":
            let id = try uuid("id")
            let current = store.tag(id)
            store.updateTag(id, name: a["name"] as? String ?? current?.name ?? "Tag", symbol: a["symbol"] as? String ?? current?.symbol)
            return .some(true)
        case "notes.deleteTag":
            store.deleteTag(try uuid("id"))
            return .some(true)
        default:
            return nil
        }
    }
}

extension WebGizmos {
    /// Tells every page that asked (`gizmate.on('notes')`) when the notes
    /// change, whoever changed them: the ring, Settings, another gizmo.
    func watchNotes(_ store: NotesStore) {
        notesWatch = store.$notes.combineLatest(store.$tags).dropFirst()
            .debounce(for: .milliseconds(60), scheduler: RunLoop.main)
            .sink { [weak self, weak store] _ in
                guard let self, let store else { return }
                let payload = WebGizmoBridge.notesPayload(store)
                for instance in self.allInstances where instance.events.contains("notes") { instance.emit("notes", payload) }
            }
    }
}
