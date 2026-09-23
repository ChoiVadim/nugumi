#!/usr/bin/env python3
"""The replica eval's MCP filter. A harness asked to rebuild one of the
person's gizmos connects here instead of to the gizmo shim, and sees a library
holding nothing but the gizmo it is building.

Every other gizmo keeps working underneath, since the person's ring and edges
stay as they are, but through this proxy it is an opaque alias (gizmo-1,
gizmo-2): workspace_inspect shows that a slot is taken, never by what, and an
alias in workspace_apply is turned back into the real id so a harness can still
move the person's things out of its way. Inspecting, running, reading the state
of or restoring anything but the own gizmo answers as if it were not there, and
the run and artifact history is cut to the own gizmo's.

Environment: REAL_GIZMO, the shim to spawn; REPLICA_GIZMO_ID, the id the
harness builds under. Standard library only.
"""

import json
import os
import subprocess
import sys
import threading

OWN = os.environ["REPLICA_GIZMO_ID"]
LOG = os.environ.get("REPLICA_PROXY_LOG")

server = subprocess.Popen([os.environ["REAL_GIZMO"], "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
out_lock = threading.Lock()
pending = {}          # request id -> (tool name, arguments)
real_to_alias = {}
alias_to_real = {}
seen_runs = set()


def log(event):
    if LOG:
        with open(LOG, "a") as handle:
            handle.write(json.dumps(event, ensure_ascii=False) + "\n")


def to_client(message):
    with out_lock:
        sys.stdout.write(json.dumps(message, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def to_server(message):
    server.stdin.write((json.dumps(message) + "\n").encode())
    server.stdin.flush()


# MARK: Who else is in the library


def learn_ids(ids):
    for gizmo_id in sorted(ids):
        if gizmo_id == OWN or gizmo_id in real_to_alias:
            continue
        alias = "gizmo-%d" % (len(real_to_alias) + 1)
        real_to_alias[gizmo_id] = alias
        alias_to_real[alias] = gizmo_id


def bootstrap():
    """Every id in the library and on the ring and edges, read over a
    connection of the proxy's own before the harness says anything."""
    probe = subprocess.Popen([os.environ["REAL_GIZMO"], "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def ask(request_id, method, params):
        probe.stdin.write((json.dumps({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params}) + "\n").encode())
        probe.stdin.flush()
        for line in probe.stdout:
            message = json.loads(line)
            if message.get("id") == request_id:
                return message.get("result") or {}
        raise SystemExit("the gizmo shim closed")

    def call(request_id, tool, arguments):
        return json.loads(ask(request_id, "tools/call", {"name": tool, "arguments": arguments})["content"][0]["text"])

    ask(1, "initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                          "clientInfo": {"name": "replica-proxy", "version": "1"}})
    probe.stdin.write(b'{"jsonrpc": "2.0", "method": "notifications/initialized"}\n')
    probe.stdin.flush()
    gizmos = call(2, "gizmos_list", {"includeDeleted": True}).get("gizmos", [])
    workspace = call(3, "workspace_inspect", {})
    probe.stdin.close()
    probe.wait(timeout=10)
    ids = {entry["id"] for entry in gizmos}
    ids |= set(sum((workspace["edges"].get(edge, []) for edge in ("top", "left", "right")), []))
    for slots in [workspace["ring"]["slots"]] + [folder["slots"] for folder in workspace["ring"]["folders"]]:
        ids |= {item["id"] for item in slots if item.get("kind") == "gizmo"}
    learn_ids(ids)


def mask(text):
    for real in sorted(real_to_alias, key=len, reverse=True):
        text = text.replace(real, real_to_alias[real])
    return text


def unmask(value):
    if isinstance(value, str):
        return alias_to_real.get(value, value)
    if isinstance(value, list):
        return [unmask(item) for item in value]
    if isinstance(value, dict):
        return {key: unmask(item) for key, item in value.items()}
    return value


# MARK: Requests


def refusal(request_id, text):
    to_client({"jsonrpc": "2.0", "id": request_id,
               "result": {"content": [{"type": "text", "text": text}], "isError": True}})


def not_there(gizmo_id):
    return "No gizmo %s is installed. Build yours under %s." % (gizmo_id, OWN)


def from_client(message):
    if message.get("method") != "tools/call":
        to_server(message)
        return
    params = message.get("params") or {}
    name = params.get("name")
    arguments = unmask(params.get("arguments") or {})
    request_id = message.get("id")
    gizmo_id = arguments.get("gizmoID")
    if gizmo_id and gizmo_id != OWN and name != "workspace_apply":
        log({"refused": name, "gizmoID": gizmo_id})
        refusal(request_id, not_there(real_to_alias.get(gizmo_id, gizmo_id)))
        return
    if name == "gizmos_stage":
        staged = (arguments.get("manifest") or {}).get("id")
        if staged and staged != OWN:
            log({"refused": name, "manifestID": staged})
            refusal(request_id, "This session builds %s; stage it under that id." % OWN)
            return
    if name == "runs_cancel" and arguments.get("runID") not in seen_runs:
        refusal(request_id, "No run %s of %s is known." % (arguments.get("runID"), OWN))
        return
    if name == "runs_inspect" and arguments.get("runID") and arguments["runID"] not in seen_runs:
        refusal(request_id, "No run %s of %s is known." % (arguments["runID"], OWN))
        return
    pending[request_id] = (name, arguments)
    to_server(dict(message, params=dict(params, arguments=arguments)))


# MARK: Replies


def own(gizmo_id):
    return gizmo_id is None or gizmo_id == OWN


def producer_of(entry):
    return ((entry or {}).get("producer") or {}).get("gizmoID")


def run_gizmo(entry):
    return ((entry or {}).get("run") or {}).get("gizmoID") or (entry or {}).get("gizmoID")


def remember_runs(value):
    if isinstance(value, dict):
        for key in ("runID", "id"):
            if isinstance(value.get(key), str) and len(value[key]) == 36:
                if key == "runID" or "operationID" in value:
                    seen_runs.add(value[key])
        for item in value.values():
            remember_runs(item)
    elif isinstance(value, list):
        for item in value:
            remember_runs(item)


def filtered(name, payload):
    """The reply with everything that is not the own gizmo's taken out, or a
    refusal text when the whole reply is somebody else's."""
    if name == "gizmos_list":
        payload["gizmos"] = [entry for entry in payload.get("gizmos", []) if entry.get("id") == OWN]
        # The count of deleted gizmos, and the hint about listing them, are
        # the person's library, not the harness's.
        if "deletedOmitted" in payload:
            payload.pop("deletedOmitted")
            payload.pop("next", None)
    elif name == "runs_inspect":
        if "runs" in payload:
            payload["runs"] = [entry for entry in payload["runs"] if own(run_gizmo(entry))]
        elif not own(run_gizmo(payload)):
            return None, "No run of %s by that id." % OWN
    elif name == "artifacts_list":
        payload["artifacts"] = [entry for entry in payload.get("artifacts", []) if own(producer_of(entry))]
    elif name == "artifacts_read" and not own(producer_of(payload) or producer_of(payload.get("artifact"))):
        return None, "No artifact of %s by that id." % OWN
    if name in ("gizmos_run", "runs_inspect"):
        remember_runs(payload)
    return payload, None


def from_server(message):
    request_id = message.get("id")
    if request_id in pending and "result" in message:
        name, arguments = pending.pop(request_id)
        result = message["result"]
        content = result.get("content") or []
        if content and content[0].get("type") == "text" and not result.get("isError"):
            try:
                payload = json.loads(content[0]["text"])
            except ValueError:
                payload = None
            if isinstance(payload, dict):
                payload, refused = filtered(name, payload)
                if refused:
                    log({"filtered": name, "arguments": arguments})
                    refusal(request_id, refused)
                    return
                content[0]["text"] = json.dumps(payload, ensure_ascii=False)
                result.pop("structuredContent", None)
    else:
        pending.pop(request_id, None)
    to_client(json.loads(mask(json.dumps(message, ensure_ascii=False))))


def pump_server():
    for line in server.stdout:
        try:
            from_server(json.loads(line))
        except ValueError:
            continue
    os._exit(0)


def main():
    bootstrap()
    threading.Thread(target=pump_server, daemon=True).start()
    for line in sys.stdin:
        try:
            message = json.loads(line)
        except ValueError:
            continue
        from_client(message)
    server.stdin.close()
    server.wait()


if __name__ == "__main__":
    main()
