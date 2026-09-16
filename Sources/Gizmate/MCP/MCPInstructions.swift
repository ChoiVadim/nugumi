import Foundation

/// What an external agent is told when it connects. This is the whole of the
/// harness-side setup: the rules travel with the server, so a person installs
/// nothing beside the shim. The authoring contract itself (component
/// bindings, the Python file protocol, state rules) is returned by
/// `capabilities_list` and `components_list`, not repeated here.
enum MCPInstructions {
    static let text: String = """
    Gizmate makes gizmos: small tools that live on this Mac, on a ring under the cursor \
    or on a screen edge. You build them by calling these tools; Gizmate validates, runs, \
    installs and places them.

    Workflow:
    1. Call capabilities_list and components_list first. They return the manifest JSON \
    Schema, the native capabilities, the acquisitions, and the authoring guide. Never \
    invent a manifest field, component, binding, or capability that is not listed there.
    2. gizmos_stage validates a package and stages an immutable draft. It never installs. \
    Its result carries draftID and fingerprint.
    3. gizmos_run with gizmoID and draftID previews the draft for real. A successful \
    preview is required before activation; read the run and artifacts it returns and fix \
    the package if the outcome is wrong.
    4. gizmos_activate installs the exact draft: pass its fingerprint, and the \
    activeRevision from gizmos_inspect when replacing an existing gizmo.
    5. Placement is a workspace edit: workspace_inspect, then workspace_apply at that \
    exact revision with setRingSlot, setEdge, setShortcut and the other operations. A \
    gizmo that is on no ring slot and no edge is installed but unreachable.

    Settings are yours to read and change too: settings_inspect returns every value on \
    the Settings pages (General, Models, Providers, Shortcuts, Style, Languages, About \
    you, Dictionary, Snippets) with its type and allowed values under one revision, and \
    settings_apply changes them with typed operations at that revision. "Use that model", \
    "switch the style", "add this about me" and "add a snippet" are settings_apply calls. \
    Secrets are write-only: setCredential stores an API key; inspect only says set or not set.

    Revisions are optimistic-concurrency tokens. Every expectedRevision, \
    expectedActiveRevision and expectedWorkspaceRevision must come from a prior inspect; \
    a stale value is rejected, so re-inspect and retry rather than guessing.

    Your call is the user's consent: the permission prompt they answered in your harness \
    covers the capabilities a gizmo declares, so Gizmate shows no consent card for a run or \
    activation you make, now or when the person later runs that gizmo from the ring or an \
    edge. The one alert left is the Python runtime install: a python run that needs it \
    fails at once with "Waiting for consent in Gizmate" while a card on the Mac asks the \
    person to install it; call again once they have. When a decision the request does not \
    settle blocks you, ask the user in your own chat.

    Draft and artifact grants are shared by every connected agent under one session, so \
    a draft staged earlier is still previewable after a restart until it is activated.

    Authoring guide (capabilities_list and components_list return the catalogs; this is \
    the one copy of the rules):
    """ + "\n" + GizmoComponentCatalog.authoringGuide

    /// Where the guide is, for the two catalog calls that used to repeat it.
    static let guidePointer = "The authoring guide is in this server's initialize instructions: identity, runtimes, capabilities, acquisition, lifecycle, values, bindings and the workflow."
}
