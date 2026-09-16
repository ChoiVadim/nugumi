import os

/// The app's os_log subsystem. One line where a decision is made lets a
/// tester answer "the ring did not open" from
/// `log stream --predicate 'subsystem == "com.gizmate.app"'` with no
/// instruments (docs/qa/mcp-tester-brief.md, "Reading the ring").
enum GizmateLog {
    static let subsystem = "com.gizmate.app"
    /// A selection snapshot for a gesture: which app was read, what AX gave,
    /// what the clipboard fallback gave, and where the run went.
    static let selection = Logger(subsystem: subsystem, category: "selection")
    /// The middle-click tap and the ring it toggles. Lines here are notices,
    /// not info: a bare `log stream` shows notice and above, and info is
    /// neither shown nor kept unless the reader remembers `--level info`.
    static let ring = Logger(subsystem: subsystem, category: "ring")
    /// The python runtime's housekeeping: what the launch prune of uv
    /// environments kept and removed, so a tester can read the count.
    static let python = Logger(subsystem: subsystem, category: "python")
    /// The library's housekeeping: which deleted gizmos the launch sweep
    /// purged because their week was up.
    static let library = Logger(subsystem: subsystem, category: "library")
}
