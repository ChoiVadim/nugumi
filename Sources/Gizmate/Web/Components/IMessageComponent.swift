import Contacts
import Foundation
import SQLite3

/// `gizmate.imessage`: the person's Messages (iMessage and SMS) on this Mac.
/// Reading is the Messages database itself, read-only, which macOS opens only
/// with Full Disk Access; names come from Contacts. Sending goes through
/// Messages' own scripting dictionary, so it is the person's account that sends.
enum IMessageComponent: WebGizmoComponent {
    static let namespace = "imessage"

    static let js = """
        imessage: {
          chats: (options = {}) => post('imessage.chats', options),
          history: (chat, options = {}) => post('imessage.history', { chat, ...options }),
          send: (chat, text, options = {}) => post('imessage.send', { chat, text, ...options }),
        },
    """

    static let docs = """
    // Messages on this Mac (iMessage and SMS). Reading needs Full Disk Access: without it a call rejects with
    // "Full Disk Access", and open('x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles') shows the switch
    imessage.chats({unread?: bool, days?: 14, limit?: 50, offset?: 0}?): Promise<{id, name, group, handles: [string], unread,
        newestUnread, lastIncoming, last: {id, text, time, mine}}[]>   // newest first, `offset` chats in (pages); unread: only chats
        // with incoming messages not yet read in Messages, the newest of them (newestUnread, a time) within `days`. Messages has no way to mark one read from outside: keep lastIncoming (a message
        // id) for a chat the person opened, and leave it out while that is still its lastIncoming
    imessage.history(chat, {limit?: 40, before?: id}?): Promise<{id, text, time, mine, from, attachments: [{path, mime, name}]}[]>
        // oldest first, the last `limit` (before that message's, for older pages); from: the sender's name in a group; any attachment shows with thumbnail(path) (HEIC and videos too)
    imessage.send(chat, text, {files?: [path]}?): Promise<true>   // through Messages itself, the files first, then the text (either
        // may be left out); macOS asks once to let Gizmate control Messages
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "chats":
            let unread = call.bool("unread") == true, days = call.number("days") ?? 14, limit = Int(call.number("limit") ?? 50)
            let offset = Int(call.number("offset") ?? 0)
            return try await Task.detached { try chats(unread: unread, days: days, limit: limit, offset: offset) }.value
        case "history":
            let chat = call.string("chat"), limit = Int(call.number("limit") ?? 40), before = call.number("before").map { Int64($0) }
            guard !chat.isEmpty else { throw WebGizmo.Problem("imessage.history: a chat id from imessage.chats()") }
            return try await Task.detached { try history(chat: chat, limit: limit, before: before) }.value
        case "send":
            let chat = call.string("chat"), text = call.string("text")
            let files = (call.args["files"] as? [Any] ?? []).map { WebGizmoBridge.url("\($0)", in: call.instance.gizmo).path }
            guard !chat.isEmpty, !text.isEmpty || !files.isEmpty else {
                throw WebGizmo.Problem("imessage.send: a chat id from imessage.chats(), and the text or files")
            }
            if let missing = files.first(where: { !FileManager.default.fileExists(atPath: $0) }) {
                throw WebGizmo.Problem("imessage.send: there is no file \(missing)")
            }
            guard call.acts("send a message in Messages") else { return true }
            let staged = try files.map(stage)
            let args = [sendScript, chat, text] + staged
            let command = "osascript -e \"$1\"" + (2...args.count).map { " \"${\($0)}\"" }.joined()
            let result = await WebGizmoBridge.exec(command, args: args, cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 60)
            guard result["code"] as? Int == 0 else {
                throw WebGizmo.Problem("imessage.send: Messages would not send it: \((result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            return true
        default:
            throw call.unknown()
        }
    }

    private static let sendScript = """
    on run argv
      set theFiles to {}
      repeat with i from 3 to count of argv
        set end of theFiles to (POSIX file (item i of argv))
      end repeat
      tell application "Messages"
        set theChat to chat id (item 1 of argv)
        repeat with f in theFiles
          send (contents of f) to theChat
        end repeat
        if (item 2 of argv) is not "" then send (item 2 of argv) to theChat
      end tell
    end run
    """

    /// A copy of a file inside Messages' own attachments folder: Messages is sandboxed, and a file it is
    /// handed from elsewhere can fail to send without a word. The folder is the person's, and Messages keeps it.
    private static func stage(_ path: String) throws -> String {
        let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Messages/Attachments/Gizmate/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: (path as NSString).lastPathComponent)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: copy)
        return copy.path
    }

    // MARK: Reading

    nonisolated private static let path = NSHomeDirectory() + "/Library/Messages/chat.db"
    /// A message Messages shows as one: not a tapback, an edit or a group event.
    nonisolated private static let shown = "m.item_type = 0 AND m.associated_message_type = 0"

    nonisolated private static func chats(unread: Bool, days: Double, limit: Int, offset: Int) throws -> [[String: Any]] {
        let db = try Database(path)
        let names = ContactNames()
        let since = (Date().timeIntervalSinceReferenceDate - days * 86400) * 1e9
        let rows = try db.rows("""
            SELECT c.ROWID, c.guid, c.display_name, c.style,
              (SELECT COUNT(*) FROM chat_message_join j JOIN message m ON m.ROWID = j.message_id
                 WHERE j.chat_id = c.ROWID AND m.is_from_me = 0 AND m.is_read = 0 AND \(shown)) AS unread,
              (SELECT MAX(m.date) FROM chat_message_join j JOIN message m ON m.ROWID = j.message_id
                 WHERE j.chat_id = c.ROWID AND m.is_from_me = 0 AND m.is_read = 0 AND \(shown)) AS newest_unread,
              (SELECT MAX(m.ROWID) FROM chat_message_join j JOIN message m ON m.ROWID = j.message_id
                 WHERE j.chat_id = c.ROWID AND m.is_from_me = 0 AND \(shown)) AS last_in,
              (SELECT MAX(j.message_date) FROM chat_message_join j WHERE j.chat_id = c.ROWID) AS last_date
            FROM chat c
            WHERE last_date IS NOT NULL \(unread ? "AND unread > 0 AND newest_unread > \(Int64(since))" : "")
            ORDER BY last_date DESC LIMIT \(max(1, limit)) OFFSET \(max(0, offset))
            """)
        return try rows.map { row in
            let id = row[0] as? Int64 ?? 0
            let handles = try db.rows("SELECT h.id FROM chat_handle_join ch JOIN handle h ON h.ROWID = ch.handle_id WHERE ch.chat_id = \(id)")
                .compactMap { $0[0] as? String }
            let last = try db.rows("""
                SELECT m.ROWID, m.text, m.attributedBody, m.is_from_me, m.date FROM chat_message_join j JOIN message m ON m.ROWID = j.message_id
                WHERE j.chat_id = \(id) AND \(shown) ORDER BY j.message_date DESC LIMIT 1
                """).first
            let group = (row[3] as? Int64) == 43 || handles.count > 1
            let title = (row[2] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (group ? handles.prefix(4).map { names.first($0) }.joined(separator: ", ") : names.full(handles.first ?? ""))
            return [
                "id": row[1] as? String ?? "", "name": title, "group": group, "handles": handles,
                "unread": row[4] as? Int64 ?? 0, "newestUnread": ms(row[5]), "lastIncoming": row[6] as? Int64 ?? 0,
                "last": last.map { ["id": $0[0] as? Int64 ?? 0, "text": text($0[1], $0[2]), "mine": ($0[3] as? Int64) == 1, "time": ms($0[4])] } ?? NSNull(),
            ]
        }
    }

    nonisolated private static func history(chat: String, limit: Int, before: Int64?) throws -> [[String: Any]] {
        let db = try Database(path)
        let names = ContactNames()
        let rows = try db.rows("""
            SELECT m.ROWID, m.text, m.attributedBody, m.is_from_me, m.date, h.id, m.cache_has_attachments
            FROM chat_message_join j JOIN message m ON m.ROWID = j.message_id LEFT JOIN handle h ON h.ROWID = m.handle_id
            WHERE j.chat_id = (SELECT ROWID FROM chat WHERE guid = ?) AND \(shown)
              \(before.map { "AND j.message_date < (SELECT message_date FROM chat_message_join WHERE message_id = \($0) LIMIT 1)" } ?? "")
            ORDER BY j.message_date DESC LIMIT \(max(1, limit))
            """, chat)
        return try rows.reversed().map { row in
            let id = row[0] as? Int64 ?? 0
            let attachments = (row[6] as? Int64) == 1 ? try db.rows("""
                SELECT a.filename, a.mime_type, a.transfer_name FROM message_attachment_join ma JOIN attachment a ON a.ROWID = ma.attachment_id
                WHERE ma.message_id = \(id)
                """).map { a -> [String: Any] in
                    ["path": ((a[0] as? String) ?? "").replacingOccurrences(of: "~", with: NSHomeDirectory(), options: .anchored),
                     "mime": a[1] as? String ?? "", "name": a[2] as? String ?? ""]
                } : []
            let mine = (row[3] as? Int64) == 1
            return ["id": id, "text": text(row[1], row[2]), "time": ms(row[4]), "mine": mine,
                    "from": mine ? "" : names.full(row[5] as? String ?? ""), "attachments": attachments]
        }
    }

    /// Milliseconds since 1970 from Messages' dates: nanoseconds since 2001 (seconds before macOS 10.13).
    nonisolated static func ms(_ value: Any?) -> Double {
        let raw = Double(value as? Int64 ?? 0)
        guard raw > 0 else { return 0 }
        return ((raw > 1e12 ? raw / 1e9 : raw) + Date.timeIntervalBetween1970AndReferenceDate) * 1000
    }

    /// The words of a message: `text`, or since macOS 13 mostly only `attributedBody`. The object
    /// replacement character marks where an attachment sits, and is dropped.
    nonisolated private static func text(_ text: Any?, _ body: Any?) -> String {
        let plain = (text as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (body as? Data).flatMap(decode) ?? ""
        return plain.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The string inside an `attributedBody`, an NSAttributedString in NSArchiver's typedstream:
    /// after the class name "NSString" come a few type bytes, "+", a length (one byte, or 0x81 and
    /// two bytes, or 0x82 and four, little-endian) and the UTF-8 text.
    /// ponytail: read by hand, since NSUnarchiver raises an Objective-C exception (a crash) on a bad blob.
    nonisolated static func decode(_ blob: Data) -> String? {
        let bytes = [UInt8](blob)
        guard let name = bytes.firstRange(of: Array("NSString".utf8)),
              let plus = bytes[name.upperBound...].prefix(12).firstIndex(of: UInt8(ascii: "+")), plus + 1 < bytes.count else { return nil }
        var at = plus + 2, length = Int(bytes[plus + 1])
        let width = length == 0x81 ? 2 : length == 0x82 ? 4 : 0
        if width > 0 {
            guard at + width <= bytes.count else { return nil }
            length = bytes[at..<at + width].reversed().reduce(0) { $0 << 8 | Int($1) }
            at += width
        }
        guard at + length <= bytes.count else { return nil }
        return String(decoding: bytes[at..<at + length], as: UTF8.self)
    }

    /// The Messages database, opened read-only.
    private final class Database {
        private var handle: OpaquePointer?

        init(_ path: String) throws {
            // Without Full Disk Access macOS refuses the file itself; say what to turn on.
            guard FileHandle(forReadingAtPath: path) != nil else {
                throw WebGizmo.Problem("imessage: Gizmate needs Full Disk Access to read Messages (System Settings › Privacy & Security › Full Disk Access)")
            }
            guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                defer { sqlite3_close(handle) }
                throw WebGizmo.Problem("imessage: Messages' database did not open: \(String(cString: sqlite3_errmsg(handle)))")
            }
            sqlite3_busy_timeout(handle, 2000)
        }

        deinit { sqlite3_close(handle) }

        func rows(_ sql: String, _ text: String? = nil) throws -> [[Any?]] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebGizmo.Problem("imessage: \(String(cString: sqlite3_errmsg(handle)))")
            }
            defer { sqlite3_finalize(statement) }
            if let text { sqlite3_bind_text(statement, 1, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            var out: [[Any?]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                out.append((0..<sqlite3_column_count(statement)).map { column -> Any? in
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER: return sqlite3_column_int64(statement, column)
                    case SQLITE_TEXT: return sqlite3_column_text(statement, column).map { String(cString: $0) }
                    case SQLITE_BLOB:
                        let count = Int(sqlite3_column_bytes(statement, column))
                        return sqlite3_column_blob(statement, column).map { Data(bytes: $0, count: count) }
                    default: return nil
                    }
                })
            }
            return out
        }
    }

    /// Names for phone numbers and addresses, from Contacts when Gizmate may read them.
    /// ponytail: read again on each call (a few hundred contacts, well under a tenth of a second); cache if that grows.
    private struct ContactNames {
        private var byKey: [String: (first: String, full: String)] = [:]

        init() {
            guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return }
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
                        CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
            var found: [String: (String, String)] = [:]
            try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
                let full = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                let name = full.isEmpty ? contact.organizationName : full
                guard !name.isEmpty else { return }
                let first = contact.givenName.isEmpty ? name : contact.givenName
                for phone in contact.phoneNumbers { found[Self.key(phone.value.stringValue)] = (first, name) }
                for mail in contact.emailAddresses { found[Self.key(mail.value as String)] = (first, name) }
            }
            byKey = found
        }

        /// A phone number by its last nine digits (so +82 10… and 010… meet), an address lowercased.
        static func key(_ handle: String) -> String {
            if handle.contains("@") { return handle.lowercased() }
            return String(handle.filter(\.isNumber).suffix(9))
        }

        func full(_ handle: String) -> String { byKey[Self.key(handle)]?.full ?? handle }
        func first(_ handle: String) -> String { byKey[Self.key(handle)]?.first ?? handle }
    }
}
