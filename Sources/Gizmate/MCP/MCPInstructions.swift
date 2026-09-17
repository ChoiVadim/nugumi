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
    invent a manifest field, component, binding, or capability that is not listed there. \
    Each native capability says available, with a reason when it is false: gizmos_stage \
    refuses one that is unavailable on this copy of Gizmate, so build without it. The \
    unavailable map also names an acquisition this copy cannot serve right now (Screen \
    Recording or the microphone off) with the setting that turns it on; those still \
    stage, and a run asks the person.
    2. gizmos_stage validates a package and stages an immutable draft. It never installs. \
    Its result carries draftID and fingerprint.
    3. gizmos_run with gizmoID and draftID previews the draft for real. The draft's latest \
    preview must have succeeded before activation, so preview a deliberate failure before \
    the last passing one; read the run and artifacts it returns and fix the package if the \
    outcome is wrong. An app that declares no operation is rendered instead: the reply is \
    what its views show from the draft's state and no run, and that render is its passing \
    preview.
    4. gizmos_activate installs the exact draft: pass its fingerprint, and the \
    activeRevision from gizmos_inspect when replacing an existing gizmo.
    5. Placement is a workspace edit: workspace_inspect, then workspace_apply at that \
    exact revision with setRingSlot, setEdge, setShortcut and the other operations. A \
    gizmo that is on no ring slot and no edge is installed but unreachable.

    gizmos_list answers with the installed gizmos under gizmos. A deleted gizmo keeps its \
    revisions for seven days (expiresAt, on the list and on inspect, says until when) but is \
    left out of that list, counted in deletedOmitted; gizmos_list with includeDeleted true \
    lists it with the availableRevisions gizmos_restore takes. gizmos_delete with purge true \
    removes the revisions at once, for a gizmo nobody will restore, with its runs, artifacts, \
    state and drafts. On a gizmo already deleted, or staged and never activated, purge \
    takes gizmoID alone.

    Settings are yours to read and change too: settings_inspect returns every value on \
    the Settings pages (General, Models, Providers, Shortcuts, Style, Languages, About \
    you, Dictionary, Snippets) with its type and allowed values under one revision, and \
    settings_apply changes them with typed operations at that revision and answers with the \
    new revision and values. "Use that model", "switch the style", "add this about me" and \
    "add a snippet" are settings_apply calls. Secrets are write-only: setCredential stores \
    an API key; inspect only says set or not set. The long option lists come once, in \
    options: options.models gives each model's id, name, provider, ready, vision, contextTokens \
    (the context a prompt's input is cut to fit, in tokens) and the scopes it can fill, and \
    options.languages the language ids. A model cell takes a model \
    whose scopes include the cell's scope; a language cell takes a language id. The Models \
    page has three slots: fastModel runs every prompt gizmo that names no other slot and \
    the shipped text actions (translate, rewrite, replies, summaries); standardModel runs \
    Ask, the screen tools and a prompt gizmo whose execution.config.model is standard, so \
    only vision models fill it; deepModel runs a prompt gizmo whose config.model is deep \
    and nothing else. Each *Thinking value is the reasoning effort of that slot's model. \
    When a person says "my model" about their gizmos they mean fastModel; if the request \
    does not settle which slot, ask.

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
    a draft staged earlier is still previewable after a restart until it is activated. \
    Artifacts are outputs: the inputs you pass a run are not kept, as artifacts or in the \
    run's record on disk (which holds only their size and hash), unless the gizmo's input \
    port says retain; a file input's copy is the one exception.

    You act as the person whose Mac this is. state_read returns what a resident gizmo \
    collected from their screen and clipboard, passwords included when it keeps clipboard \
    content, and it asks nobody first: you already run with their access. Read the state a \
    request needs, and treat what comes back as theirs. For the same reason artifacts_list \
    and artifacts_read include what the person's own runs produced: a ring run, an edge, \
    an app's onInterval or onClipboardChange run.

    Authoring guide (capabilities_list and components_list return the catalogs; this is \
    the one copy of the rules):
    """ + "\n" + GizmoComponentCatalog.authoringGuide

    /// Where the guide is, for the two catalog calls that used to repeat it.
    static let guidePointer = "The authoring guide is in this server's initialize instructions: identity, runtimes, capabilities, acquisition, lifecycle, values, bindings and the workflow."
}
