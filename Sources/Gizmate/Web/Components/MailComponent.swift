import Foundation

/// `gizmate.mail`: a message in Apple Mail, through its own scripting
/// dictionary, with files from this Mac attached: a draft to look over, or
/// sent at once. macOS asks once to let Gizmate control Mail.
enum MailComponent: WebGizmoComponent {
    static let namespace = "mail"

    static let js = """
        mail: {
          compose: (message = {}) => post('mail.compose', message),
        },
    """

    static let docs = """
    // Apple Mail
    mail.compose({to, cc?, bcc?, subject?, body?, attachments?: [path], send?: false}): Promise<true>   // to/cc/bcc: an address or a
        // list. A draft window in Mail by default, for the person to check and send; send: true sends it at once (only when they asked
        // for that). Any account Mail has (Gmail, iCloud, work). Not run in a preview
    """

    private static let script = """
    on run argv
      set toList to paragraphs of item 1 of argv
      set ccList to paragraphs of item 2 of argv
      set bccList to paragraphs of item 3 of argv
      set fileList to paragraphs of item 6 of argv
      set sendNow to (item 7 of argv is "1")
      tell application "Mail"
        set m to make new outgoing message with properties {subject:(item 4 of argv), content:(item 5 of argv), visible:(not sendNow)}
        tell m
          repeat with a in toList
            if a as text is not "" then make new to recipient at end of to recipients with properties {address:(a as text)}
          end repeat
          repeat with a in ccList
            if a as text is not "" then make new cc recipient at end of cc recipients with properties {address:(a as text)}
          end repeat
          repeat with a in bccList
            if a as text is not "" then make new bcc recipient at end of bcc recipients with properties {address:(a as text)}
          end repeat
        end tell
        repeat with f in fileList
          if f as text is not "" then
            tell content of m to make new attachment with properties {file name:(POSIX file (f as text))} at after last paragraph
          end if
        end repeat
        if sendNow then
          if (count of fileList) > 0 then delay 1
          send m
        else
          activate
        end if
      end tell
      return "ok"
    end run
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard call.name == "compose" else { throw call.unknown() }
        func list(_ key: String) -> [String] { (call.args[key] as? [Any] ?? (call.args[key].map { [$0] } ?? [])).map { "\($0)" }.filter { !$0.isEmpty } }
        let to = list("to")
        guard !to.isEmpty else { throw WebGizmo.Problem("mail.compose: to, an address or a list") }
        let files = list("attachments").map { WebGizmoBridge.url($0, in: call.instance.gizmo).path }
        if let missing = files.first(where: { !FileManager.default.fileExists(atPath: $0) }) {
            throw WebGizmo.Problem("mail.compose: there is no file \(missing)")
        }
        let send = call.bool("send") == true
        guard call.acts(send ? "send an email to \(to.joined(separator: ", "))" : "open a Mail draft to \(to.joined(separator: ", "))") else { return true }
        let result = await WebGizmoBridge.exec("osascript -e \"$1\" \"$2\" \"$3\" \"$4\" \"$5\" \"$6\" \"$7\" \"$8\"",
                                               args: [script, to.joined(separator: "\n"), list("cc").joined(separator: "\n"), list("bcc").joined(separator: "\n"),
                                                      call.string("subject"), call.string("body"), files.joined(separator: "\n"), send ? "1" : "0"],
                                               cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 60)
        guard result["code"] as? Int == 0 else {
            throw WebGizmo.Problem("mail.compose: Mail would not take it: \((result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return true
    }
}
