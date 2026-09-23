#!/usr/bin/env python3
"""The stranger eval. Scripts/stranger-eval.sh is the entry point and says how
to run it; cases.json beside this file says what each request must build.

Each case is one harness run (Claude Code or Codex) that knows Gizmate only
through the MCP server, followed by this script's own reading of the server.
The harness's reply is recorded and never graded: a gizmo is built when
gizmos_inspect and workspace_inspect say so.

Standard library only, and Python 3.9, the one macOS's developer tools ship.
"""

from __future__ import annotations

import ctypes
import json
import os
import queue
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
OUT = os.environ.get("EVAL_OUT") or os.path.join(ROOT, ".build", "stranger-eval")
CASES = os.environ.get("EVAL_CASES") or os.path.join(HERE, "cases.json")

HARNESS = os.environ.get("HARNESS", "claude")
MODEL = os.environ.get("MODEL") or None
TIMEOUT_SECONDS = int(os.environ.get("TIMEOUT_SECONDS", "900"))
GIZMO = os.environ.get("GIZMO") or os.path.join(ROOT, ".build", "debug", "gizmo")

# Each run builds under its own ids. A deleted gizmo keeps its revisions and
# stays listed, so a second run under the same id met the first run's
# tombstone ("eval.pomodoro already exists"), and a stranger never reuses an id.
RUN_ID = datetime.now().strftime("%m%d%H%M%S")

BUILT = "built"
SKIPPED = "skipped"
SHAPE_DIFFERS = "built but shape differs"
COULD_NOT_BUILD = "could not build"
TIMED_OUT = "timed out"
HARNESS_ERROR = "harness error"
NOT_CHECKED = "not checked"

# Fixed for every case. It says how to behave, never what to build: the day
# it names a field, a capability or a trigger, the eval grades this prompt
# instead of the server (see CLAUDE.md, "Tool generation: the validation set").
SYSTEM_PROMPT = """\
You are the coding agent of a person who uses Gizmate on this Mac, and they \
have just asked you for something. Build it through the gizmate MCP server.

- Learn Gizmate only from what the server says: its instructions, its tool \
descriptions and what its tools return. Do not read Gizmate's source code, \
repository or documentation on disk, and do not search the web about it.
- Build it end to end: stage, preview, activate, and place it on the ring or the \
edge the request names (the ring when it names no place). A gizmo that is not \
activated and placed is not built.
- Make a new gizmo under exactly the id you are given. Do not restore, copy or \
re-place a gizmo that already exists. Any ring folder you create gets an id that \
starts with "eval-".
- Nobody will answer a question in this session. When the request leaves a choice \
open, choose what a careful agent would, keep the person's existing gizmos \
reachable, and say what you chose.
- Files you need for a preview go in the current directory.
- If it cannot be built as asked, stop and say so rather than delivering half of it.

End your reply with exactly one line:
BUILT <gizmo id> ON <ring|top|left|right>
or, when the request changes Settings rather than making a gizmo:
DONE: <what you changed>
or:
COULD NOT BUILD: <the reason>"""


class MCPError(Exception):
    """The server did not answer, or answered with a protocol error."""


class ToolError(Exception):
    """A tool ran and refused: the text a model would read."""


class MCP:
    """One connection through the gizmo shim, the same way a harness connects.
    Every request has a deadline: an app-modal alert in Gizmate stops the
    main queue, and a checker that waits forever is no checker."""

    def __init__(self, timeout=20):
        self.process = subprocess.Popen([GIZMO, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.PIPE)
        self.lines = queue.Queue()
        self.next_id = 0
        threading.Thread(target=self._pump, daemon=True).start()
        self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                    "clientInfo": {"name": "stranger-eval", "version": "1"}}, timeout)
        self._send({"jsonrpc": "2.0", "method": "notifications/initialized"})

    def _pump(self):
        for line in self.process.stdout:
            self.lines.put(line)
        self.lines.put(None)

    def _send(self, message):
        self.process.stdin.write((json.dumps(message) + "\n").encode())
        self.process.stdin.flush()

    def request(self, method, params, timeout):
        self.next_id += 1
        request_id = self.next_id
        try:
            self._send({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params})
        except BrokenPipeError:
            raise MCPError("the gizmo shim exited: " + self.process.stderr.read().decode(errors="replace").strip())
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise MCPError("Gizmate did not answer %s within %d s" % (method, timeout))
            try:
                line = self.lines.get(timeout=remaining)
            except queue.Empty:
                continue
            if line is None:
                raise MCPError("the connection closed: " + self.process.stderr.read().decode(errors="replace").strip())
            message = json.loads(line)
            if message.get("id") != request_id:
                continue
            if "error" in message:
                raise MCPError(message["error"].get("message", "error"))
            return message["result"]

    def call(self, tool, arguments=None, timeout=60):
        result = self.request("tools/call", {"name": tool, "arguments": arguments or {}}, timeout)
        text = result["content"][0]["text"]
        if result.get("isError"):
            raise ToolError(text)
        return json.loads(text)

    def close(self):
        try:
            self.process.stdin.close()
            self.process.wait(timeout=5)
        except Exception:
            self.process.kill()


def say(text):
    """Progress, on stderr; stdout carries only the summary."""
    sys.stderr.write(text + "\n")
    sys.stderr.flush()


def now():
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


# MARK: Preconditions


def socket_path():
    root = os.environ.get("GIZMATE_DATA_ROOT") or os.path.expanduser("~/Library/Application Support/Gizmate")
    return os.path.join(root, "mcp.sock")


def refuse(text):
    sys.stderr.write("stranger-eval: " + text + "\n")
    sys.exit(2)


def case_gizmo_id(case):
    """The id a case builds under in this run."""
    return "%s.%s" % (case["id"], RUN_ID)


def matches(case, word):
    """A filter names a case by its id or by a word of its request: "calendar"
    and "folder" selected nothing when only ids counted."""
    word = word.lower()
    return word in case["id"].lower() or word in case["request"].lower()


# Capabilities that act on what the person sees. While the screen is locked they
# refuse, so nothing is moved or switched out of sight, their previews fail and
# nothing can be activated: a case built on them then grades the lock, not the
# model.
ACTS_ON_SCREEN = ("window.place", "system.appearance", "app.activate")


def screen_locked():
    """Whether this login session's screen is locked, as
    CGSessionCopyCurrentDictionary's CGSSessionScreenIsLocked says. Through
    ctypes, since the eval runs on the standard library; unknown reads as
    unlocked, so a case runs rather than skips."""
    try:
        foundation = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        graphics = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    except OSError:
        return False
    graphics.CGSessionCopyCurrentDictionary.restype = ctypes.c_void_p
    foundation.CFStringCreateWithCString.restype = ctypes.c_void_p
    foundation.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
    foundation.CFDictionaryGetValue.restype = ctypes.c_void_p
    foundation.CFDictionaryGetValue.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    foundation.CFBooleanGetValue.restype = ctypes.c_bool
    foundation.CFBooleanGetValue.argtypes = [ctypes.c_void_p]
    foundation.CFRelease.argtypes = [ctypes.c_void_p]
    session = graphics.CGSessionCopyCurrentDictionary()
    if not session:
        return False
    key = foundation.CFStringCreateWithCString(None, b"CGSSessionScreenIsLocked", 0x08000100)  # UTF-8
    value = foundation.CFDictionaryGetValue(session, key)
    locked = bool(value) and foundation.CFBooleanGetValue(value)
    foundation.CFRelease(key)
    foundation.CFRelease(session)
    return locked


def skip_reason(case, unavailable, locked=screen_locked):
    """Why the case is not run, or None: its skip, when no copy of Gizmate can
    serve it (the Wi-Fi name is out of the catalog on purpose), what this copy
    cannot, from capabilities_list, or a locked screen. A case asks for one of
    its capabilities (or acquisitions, or deliveries); it is skipped only when
    every one of them is unavailable. The lock is read when the case comes up,
    since the person may unlock the Mac while the eval runs."""
    if case.get("skip"):
        return case["skip"]
    built = case["built"]
    for wanted in (built.get("capability") or [], built.get("acquisition") or [],
                   [delivery_capability(name) for name in built.get("delivery") or []]):
        if wanted and all(name in unavailable for name in wanted):
            return "capability unavailable on this copy: " + "; ".join("%s: %s" % (name, unavailable[name]) for name in wanted)
    wanted = built.get("capability") or []
    if wanted and all(name in ACTS_ON_SCREEN for name in wanted) and locked():
        return "screen locked: %s refuses while it is, so no preview can pass" % " or ".join(wanted)
    return None


def preconditions(argv):
    if HARNESS not in ("claude", "codex"):
        refuse("HARNESS is %r; it is claude or codex." % HARNESS)
    if not shutil.which(HARNESS):
        refuse("%s is not on PATH, and HARNESS=%s runs every case through it." % (HARNESS, HARNESS))
    if not os.access(GIZMO, os.X_OK):
        refuse("no gizmo shim at %s. Run swift build (or set GIZMO to one)." % GIZMO)
    if not os.path.exists(socket_path()):
        refuse("Gizmate is not running: no socket at %s. Start it (swift run Gizmate) and run again." % socket_path())
    with open(CASES) as handle:
        cases = json.load(handle)["cases"]
    selected = [case for case in cases if not argv or any(matches(case, word) for word in argv)]
    if not selected:
        refuse("no case id or request contains %s." % " or ".join(repr(word) for word in argv))
    try:
        mcp = MCP(timeout=15)
        mcp.request("ping", {}, 15)
        unavailable = mcp.call("capabilities_list").get("catalog", {}).get("unavailable", {})
    except (MCPError, ToolError) as error:
        refuse("Gizmate is running but does not answer over MCP (%s). An alert left open on the Mac "
               "blocks every call until it is dismissed." % error)
    return selected, mcp, unavailable


# MARK: Reading the server


def ring_reach(workspace):
    """The gizmos and folders a person can reach from the root ring. A folder
    no slot points at is kept in ring.folders and shown nowhere."""
    folders = {folder["id"]: folder for folder in workspace["ring"]["folders"]}
    gizmos, reached = set(), set()

    def walk(slots):
        for item in slots:
            if item.get("kind") == "gizmo":
                gizmos.add(item["id"])
            elif item.get("kind") == "folder" and item["id"] in folders and item["id"] not in reached:
                reached.add(item["id"])
                walk(folders[item["id"]]["slots"])

    walk(workspace["ring"]["slots"])
    return gizmos, reached


def placements(workspace, gizmo_id):
    places = ["ring"] if gizmo_id in ring_reach(workspace)[0] else []
    return places + [edge for edge in ("top", "left", "right") if gizmo_id in workspace["edges"].get(edge, [])]


def deliveries(operation):
    found = [port["delivery"] for port in operation.get("outputs", []) if port.get("delivery")]
    execution = operation.get("execution", {})
    capability = execution.get("capability") or ""
    if execution.get("runtime") == "native" and capability.startswith("delivery."):
        found.append(capability[len("delivery."):])
    return found


def delivery_capability(delivery):
    """The capability an output's delivery runs, named as
    GizmoPlatform.capability(of:) names it. A record with delivery calendar
    writes Calendar as surely as a native calendar.createEvent operation does."""
    return "calendar.createEvent" if delivery == "calendar" else "delivery." + delivery


def capabilities(operation):
    """The native capabilities an operation uses: its own, and the ones its
    outputs' deliveries run."""
    execution = operation.get("execution", {})
    used = [execution["capability"]] if execution.get("runtime") == "native" and execution.get("capability") else []
    return used + [delivery_capability(port["delivery"]) for port in operation.get("outputs", []) if port.get("delivery")]


def acquisitions(operation):
    return [name for port in operation.get("inputs", []) for name in port.get("acquisition", [])]


def speak_rate(operation):
    """slow, normal or fast for a native delivery.speak operation, else None.
    config.rate is a word or the synthesizer's number, 0.5 being normal."""
    execution = operation.get("execution", {})
    if execution.get("capability") != "delivery.speak":
        return None
    rate = (execution.get("config") or {}).get("rate", "normal")
    if isinstance(rate, (int, float)) and not isinstance(rate, bool):
        return "slow" if rate < 0.5 else ("fast" if rate > 0.5 else "normal")
    return rate


def model_slot(operation):
    """The Settings model slot a prompt operation runs on, else None."""
    execution = operation.get("execution", {})
    if execution.get("runtime") != "prompt":
        return None
    return (execution.get("config") or {}).get("model", "fast")


def view_tree(views):
    for view in views:
        yield view
        for child in view_tree(view.get("children", [])):
            yield child


def observe(manifest, workspace, enabled):
    views = list(view_tree(manifest.get("views", [])))
    return {
        "experience": manifest.get("experience"),
        "enabled": enabled,
        "revision": manifest.get("revision"),
        "operations": [{
            "id": operation["id"],
            "runtime": operation.get("execution", {}).get("runtime"),
            "capability": capabilities(operation),
            "acquisition": acquisitions(operation),
            "delivery": deliveries(operation),
            "speakRate": speak_rate(operation),
            "modelSlot": model_slot(operation),
            "inputDefaults": {port["name"]: port["defaultValue"] for port in operation.get("inputs", [])
                              if "defaultValue" in port},
            "sensitive": [port["name"] for port in operation.get("outputs", []) if port.get("sensitive")],
        } for operation in manifest.get("operations", [])],
        "lifecycle": manifest.get("lifecycle"),
        "badge": manifest.get("badge"),
        "components": sorted({view.get("component") for view in views}),
        "events": sorted({action.get("event") for view in views for action in view.get("actions", [])}),
        "controls": sorted({control.get("kind") for view in views for control in view.get("controls", [])}),
        "persistence": manifest["state"].get("persistence", "persistent") if manifest.get("state") else None,
        "placement": placements(workspace, manifest["id"]),
    }


def either(values):
    return " or ".join(values)


def differences(want, seen):
    """What the server holds that the request's shape does not, one sentence each."""
    found = []
    if not seen["enabled"]:
        found.append("it is installed but disabled")
    if want.get("experience") and seen["experience"] != want["experience"]:
        found.append("it is a %s, and the request needs a %s" % (seen["experience"], want["experience"]))
    operations = seen["operations"]
    if not operations:
        found.append("it has no operation")
    # The ring and a shortcut run a tool's first operation and nothing else.
    judged = operations[:1] if seen["experience"] == "tool" else operations

    def check(key, values_of, noun):
        wanted = want.get(key)
        if not wanted:
            return
        if not any(set(wanted) & set(values_of(operation)) for operation in judged):
            have = sorted({value for operation in judged for value in values_of(operation)})
            subject = "its first operation has" if seen["experience"] == "tool" else "its operations have"
            found.append("%s %s %s; the request needs %s" % (
                subject, noun, either(have) if have else "none", either(wanted)))

    check("runtime", lambda operation: [operation["runtime"]], "runtime")
    check("acquisition", lambda operation: operation["acquisition"], "acquisition")
    check("delivery", lambda operation: operation["delivery"], "delivery")
    check("capability", lambda operation: operation["capability"], "capability")
    check("speakRate", lambda operation: [operation["speakRate"]] if operation["speakRate"] else [], "speech rate")
    # A slot is how a prompt is made, not whether one is: it grades only a prompt.
    prompts = [operation for operation in judged if operation["modelSlot"]]
    if want.get("modelSlot") and prompts and not any(operation["modelSlot"] in want["modelSlot"] for operation in prompts):
        found.append("%s on the %s model slot; the request needs %s" % (
            "its first operation runs" if seen["experience"] == "tool" else "its prompts run",
            either(sorted({operation["modelSlot"] for operation in prompts})), either(want["modelSlot"])))
    if want.get("sensitive") and not any(operation["sensitive"] for operation in judged):
        found.append("%s sensitive output; the request needs one" % (
            "its first operation has no" if seen["experience"] == "tool" else "none of its operations has a"))
    for name, values in sorted((want.get("inputDefault") or {}).items()):
        if not any(operation["inputDefaults"].get(name) in values for operation in judged):
            have = sorted({json.dumps(operation["inputDefaults"][name]) for operation in judged
                           if name in operation["inputDefaults"]})
            found.append("%s input %s defaults to %s; the request needs %s" % (
                "its first operation's" if seen["experience"] == "tool" else "its operations'", name,
                either(have) if have else "nothing", either(values)))
    lifecycle = seen["lifecycle"] or {}
    wanted_triggers = want.get("lifecycle") or []
    # A list of names is one choice; a list of lists needs one trigger from each.
    groups = wanted_triggers if wanted_triggers and isinstance(wanted_triggers[0], list) else [wanted_triggers] if wanted_triggers else []
    have = sorted(name for name in lifecycle if name.startswith("on") and lifecycle[name])
    triggers = []
    for group in groups:
        set_here = [name for name in group if lifecycle.get(name)]
        if not set_here:
            found.append("its lifecycle sets %s; the request needs %s" % (
                either(have) if have else "no trigger", either(group)))
        triggers += set_here
    if want.get("everySeconds") and triggers:
        interval = {"onRefresh": "refreshIntervalSeconds", "onInterval": "intervalSeconds"}
        timed = [name for name in triggers if name in interval]
        periods = [lifecycle.get(interval[name]) for name in timed]
        if timed and not any(period is not None and period <= want["everySeconds"] for period in periods):
            found.append("%s runs every %s s; the request needs %s s or less" % (
                either(timed), either([str(period) for period in periods]), want["everySeconds"]))
    if want.get("event") and not set(want["event"]) & set(seen["events"]):
        found.append("its views have %s actions; the request needs %s" % (
            either(seen["events"]) if seen["events"] else "no", either(want["event"])))
    if want.get("control") and not set(want["control"]) & set(seen["controls"]):
        found.append("its views have %s controls; the request needs %s" % (
            either(seen["controls"]) if seen["controls"] else "no", either(want["control"])))
    if want.get("component") and not set(want["component"]) & set(seen["components"]):
        found.append("its views are %s; the request needs %s" % (
            either(seen["components"]) if seen["components"] else "none", either(want["component"])))
    if want.get("badge") and not seen["badge"]:
        found.append("it binds no badge; the request needs a value on its edge tab")
    if want.get("persistence") and seen["persistence"] != want["persistence"]:
        found.append("its state is %s; the request needs %s state" % (
            seen["persistence"] or "not declared", want["persistence"]))
    place = want.get("placement")
    if place:
        placed = seen["placement"]
        ok = bool(set(placed) & {"top", "left", "right"}) if place == "edge" else place in placed
        if not ok:
            where = " and ".join(placed) if placed else "nowhere"
            found.append("it is placed %s; the request needs %s" % (
                where, "an edge" if place == "edge" else ("the ring" if place == "ring" else "the %s edge" % place)))
    return found


SCALAR_CELLS = {"boolean", "enum", "model", "language", "text"}


def settings_cells(mcp):
    inspected = mcp.call("settings_inspect")
    cells = {}
    for page, keys in inspected["pages"].items():
        for key, cell in keys.items():
            cells["%s.%s" % (page, key)] = cell
    return cells


def settings_changes(before, after):
    return sorted(name for name in after if before.get(name, {}).get("value") != after[name].get("value"))


def grade_settings(want, before, after):
    changed = set(settings_changes(before, after))
    found = []
    for group in want.get("changed", []):
        if not changed & set(group):
            found.append("none of %s changed" % ", ".join(group))
    for name, value in want.get("equals", {}).items():
        have = after.get(name, {}).get("value")
        if have != value:
            found.append("%s is %s, not %s" % (name, json.dumps(have), json.dumps(value)))
    for name, words in want.get("contains", {}).items():
        text = str(after.get(name, {}).get("value", "")).lower()
        missing = [word for word in words if word.lower() not in text]
        if missing:
            found.append("%s does not mention %s" % (name, " or ".join(missing)))
    return found, sorted(changed)


def restore_settings(mcp, before):
    """Put back every scalar cell a case changed, so the next case starts from
    the person's own Settings: a switched Fast model would decide whether a
    later image request can be built at all."""
    restored, kept = [], []
    for attempt in range(3):
        inspected = mcp.call("settings_inspect")
        after = {"%s.%s" % (page, key): cell for page, keys in inspected["pages"].items() for key, cell in keys.items()}
        operations = []
        restored, kept = [], []
        for name in settings_changes(before, after):
            page, key = name.split(".", 1)
            if name in before and after[name].get("type") in SCALAR_CELLS:
                operations.append({"op": "set", "page": page, "key": key, "value": before[name]["value"]})
                restored.append(name)
            else:
                kept.append(name)
        if not operations:
            return restored, kept
        try:
            mcp.call("settings_apply", {"expectedRevision": inspected["revision"], "operations": operations})
            return restored, kept
        except ToolError as error:
            if "revision" not in str(error) or attempt == 2:
                return [], kept + ["%s (restore refused: %s)" % (name, error) for name in restored]
    return restored, kept


# MARK: Harness


def user_prompt(case):
    lines = ['The person asked: "%s"' % case["request"]]
    if "settings" not in case["built"]:
        lines.append("Gizmo id: %s" % case_gizmo_id(case))
    return "\n".join(lines)


def harness_command(workdir, last_message):
    if HARNESS == "claude":
        config = os.path.join(workdir, ".stranger-eval-mcp.json")
        with open(config, "w") as handle:
            json.dump({"mcpServers": {"gizmate": {"command": GIZMO, "args": ["mcp"]}}}, handle)
        command = ["claude", "-p", "--output-format", "stream-json", "--verbose",
                   "--strict-mcp-config", "--mcp-config", config,
                   "--tools", "Bash,Read,Write,Edit,Glob,Grep",
                   "--allowedTools", "mcp__gizmate,Bash,Read,Write,Edit,Glob,Grep",
                   "--permission-mode", "dontAsk", "--setting-sources", "local",
                   "--no-session-persistence", "--append-system-prompt", SYSTEM_PROMPT]
        return command + (["--model", MODEL] if MODEL else []), False
    command = ["codex", "exec", "--json", "--skip-git-repo-check", "--ephemeral", "--ignore-user-config",
               "-C", workdir, "-s", "workspace-write",
               "-c", "mcp_servers.gizmate.command=%s" % json.dumps(GIZMO),
               "-c", 'mcp_servers.gizmate.args=["mcp"]',
               "-c", "mcp_servers.gizmate.tool_timeout_sec=600",
               # A person running codex approves the tools they registered; exec
               # has nobody to ask, and refuses every destructive-annotated call.
               "-c", 'mcp_servers.gizmate.default_tools_approval_mode="approve"',
               "-o", last_message]
    return command + (["-m", MODEL] if MODEL else []) + ["-"], True


def stop(process):
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(process.pid, sig)
            process.wait(timeout=10)
            return
        except (ProcessLookupError, subprocess.TimeoutExpired):
            continue


def run_harness(case, directory):
    """One harness process in an empty directory, killed with its children at
    the wall-clock limit. Returns what the transcript says it did."""
    workdir = tempfile.mkdtemp(prefix="stranger-eval-")
    transcript = os.path.join(directory, "transcript.jsonl")
    errors = os.path.join(directory, "stderr.txt")
    last_message = os.path.join(directory, "reply.txt")
    command, prompt_carries_instructions = harness_command(workdir, last_message)
    prompt = user_prompt(case)
    if prompt_carries_instructions:
        prompt = SYSTEM_PROMPT + "\n\n" + prompt
    environment = dict(os.environ, MCP_TOOL_TIMEOUT="600000")
    started = time.monotonic()
    timed_out = False
    with open(transcript, "w") as out, open(errors, "w") as err:
        process = subprocess.Popen(command, cwd=workdir, stdin=subprocess.PIPE, stdout=out, stderr=err,
                                   env=environment, start_new_session=True)
        process.stdin.write(prompt.encode())
        process.stdin.close()
        try:
            process.wait(timeout=TIMEOUT_SECONDS)
        except subprocess.TimeoutExpired:
            timed_out = True
            stop(process)
        except BaseException:
            # Its own session keeps it out of a Ctrl-C's reach, so an
            # interrupted eval must stop it before cleaning up under it.
            stop(process)
            raise
    shutil.rmtree(workdir, ignore_errors=True)
    outcome = read_claude(transcript) if HARNESS == "claude" else read_codex(transcript, last_message)
    outcome.update({"exitCode": process.returncode, "timedOut": timed_out,
                    "seconds": round(time.monotonic() - started), "transcript": os.path.relpath(transcript, ROOT)})
    if not outcome.get("reply") and os.path.exists(errors):
        with open(errors) as handle:
            outcome["stderr"] = handle.read()[-2000:]
    with open(last_message, "w") as handle:
        handle.write(outcome.get("reply") or "")
    return outcome


def events(path):
    with open(path) as handle:
        for line in handle:
            try:
                yield json.loads(line)
            except ValueError:
                continue


# What each harness says when the server went away under it: Gizmate restarted
# or quit mid-case. Neither harness reconnects inside one non-interactive run.
DISCONNECTED = re.compile(r"is not connected|[Tt]ransport (channel )?closed|[Cc]onnection closed")


def tally(calls):
    by_tool = {}
    for call in calls:
        by_tool[call["tool"]] = by_tool.get(call["tool"], 0) + 1
    return {"total": len(calls), "failed": sum(1 for call in calls if call["failed"]), "byTool": by_tool,
            "list": calls}


def read_claude(path):
    calls, others, pending = [], {}, {}
    reply, error, cost, disconnected = None, None, None, False
    for event in events(path):
        kind = event.get("type")
        if kind == "assistant":
            for block in event["message"].get("content", []):
                if block.get("type") == "tool_use":
                    name = block.get("name", "")
                    if name.startswith("mcp__gizmate__"):
                        call = {"tool": name[len("mcp__gizmate__"):], "failed": False,
                                "gizmoID": (block.get("input") or {}).get("gizmoID")}
                        calls.append(call)
                        pending[block.get("id")] = call
                    else:
                        others[name] = others.get(name, 0) + 1
        elif kind == "user":
            for block in event["message"].get("content", []):
                if isinstance(block, dict) and block.get("type") == "tool_result" and block.get("tool_use_id") in pending:
                    pending[block["tool_use_id"]]["failed"] = bool(block.get("is_error"))
                    if block.get("is_error") and DISCONNECTED.search(json.dumps(block.get("content"))):
                        disconnected = True
        elif kind == "result":
            reply = event.get("result")
            cost = event.get("total_cost_usd")
            if event.get("is_error") or event.get("subtype") != "success":
                error = reply or event.get("subtype")
    return {"calls": tally(calls), "otherTools": others, "reply": reply, "harnessError": error, "costUSD": cost,
            "disconnected": disconnected}


def read_codex(path, last_message):
    calls, others = [], {}
    reply, error, disconnected = None, None, False
    for event in events(path):
        item = event.get("item") or {}
        if event.get("type") == "item.completed" and item.get("type") == "mcp_tool_call" and item.get("server") == "gizmate":
            result = item.get("result") or {}
            if item.get("error") and DISCONNECTED.search(json.dumps(item["error"])):
                disconnected = True
            calls.append({"tool": item.get("tool"), "failed": bool(item.get("error") or result.get("isError")),
                          "gizmoID": (item.get("arguments") or {}).get("gizmoID")})
        elif event.get("type") == "item.completed" and item.get("type") not in (None, "mcp_tool_call", "agent_message",
                                                                                "error", "reasoning"):
            others[item["type"]] = others.get(item["type"], 0) + 1
        elif event.get("type") == "item.completed" and item.get("type") == "agent_message":
            reply = item.get("text")
        elif event.get("type") in ("turn.failed", "error"):
            error = json.dumps(event.get("error") or event.get("message") or event)[:500]
    if os.path.exists(last_message):
        with open(last_message) as handle:
            reply = handle.read() or reply
    return {"calls": tally(calls), "otherTools": others, "reply": reply, "harnessError": error,
            "disconnected": disconnected}


def claim(reply):
    """What the harness said it did, kept beside the verdict and never in it.
    Its last line of the agreed shape counts; prose above may quote the shapes."""
    lines = [line.strip().strip("`*") for line in (reply or "").strip().splitlines() if line.strip()]
    for line in reversed(lines):
        could_not = re.match(r"COULD NOT BUILD:\s*(.+)", line)
        if could_not:
            return {"couldNotBuild": could_not.group(1).strip()}
        built = re.match(r"BUILT\s+(\S+)\s+ON\s+(\S+)", line)
        if built:
            return {"gizmoID": built.group(1).strip("`"), "placement": built.group(2).strip("`.")}
        done = re.match(r"DONE:\s*(.+)", line)
        if done:
            return {"done": done.group(1).strip()}
    return {"unparsed": lines[-1][:300] if lines else ""}


# MARK: A case


def run_case(mcp, case, index, count):
    directory = os.path.join(OUT, case["id"])
    os.makedirs(directory, exist_ok=True)
    say("[%d/%d] %s: %s" % (index, count, case["id"], case["request"]))
    before = settings_cells(mcp)
    outcome = run_harness(case, directory)
    mcp = reconnect(mcp)
    want = case["built"]
    result = {"id": case["id"], "gizmoID": case_gizmo_id(case), "request": case["request"], "from": case.get("from"), "built": want,
              "claim": claim(outcome.get("reply")), **outcome}

    if "settings" in want:
        after = settings_cells(mcp)
        found, changed = grade_settings(want["settings"], before, after)
        result["settingsChanged"] = changed
        if not changed:
            verdict, reason = COULD_NOT_BUILD, "Settings are unchanged"
        elif found:
            verdict, reason = SHAPE_DIFFERS, "; ".join(found)
        else:
            verdict, reason = BUILT, ""
        result["differences"] = found
    else:
        verdict, reason = grade_gizmo(mcp, case, result)
        changed = settings_changes(before, settings_cells(mcp))
        if changed:
            result["settingsChanged"] = changed

    if result.get("settingsChanged"):
        result["settingsRestored"], result["settingsNotRestored"] = restore_settings(mcp, before)

    restored_own = [call for call in outcome["calls"]["list"]
                    if call["tool"] == "gizmos_restore" and (call.get("gizmoID") or "").startswith("eval.")]
    if restored_own and verdict in (BUILT, SHAPE_DIFFERS):
        verdict, reason = COULD_NOT_BUILD, "it restored an earlier eval run's gizmo instead of building one"
    if outcome["timedOut"]:
        held = "" if verdict == COULD_NOT_BUILD else "; by then the server held: %s%s" % (
            verdict, " (%s)" % reason if reason else "")
        verdict, reason = TIMED_OUT, "no reply within %d s%s" % (TIMEOUT_SECONDS, held)
    elif outcome.get("harnessError") and verdict == COULD_NOT_BUILD:
        verdict, reason = HARNESS_ERROR, str(outcome["harnessError"])[:300]
    elif not outcome.get("reply") and verdict == COULD_NOT_BUILD:
        verdict = HARNESS_ERROR
        reason = "exited %s with no reply: %s" % (outcome["exitCode"], (outcome.get("stderr") or "").strip()[-300:])
    result["verdict"], result["reason"] = verdict, reason
    return mcp, result


def inspect_installed(mcp, gizmo_id):
    try:
        return mcp.call("gizmos_inspect", {"gizmoID": gizmo_id}), ""
    except ToolError as error:
        return None, str(error)


def grade_gizmo(mcp, case, result):
    built_as = case_gizmo_id(case)
    said = result["claim"]
    inspected, missing = inspect_installed(mcp, built_as)
    other = said.get("gizmoID") or ""
    if inspected is None and other.startswith("eval.") and other != built_as:
        # The id it was given is part of the request; building under another
        # is still a build, graded where the server says it is.
        inspected, missing = inspect_installed(mcp, other)
        if inspected is not None:
            result["gradedAs"] = other
    if inspected is None or inspected.get("deleted") or inspected.get("unavailable") or inspected.get("staged"):
        if "couldNotBuild" in said:
            return COULD_NOT_BUILD, "COULD NOT BUILD: " + said["couldNotBuild"]
        if inspected is not None:
            # A draft inspects like an installed gizmo, with staged true and
            # what to call next; it is still not installed.
            missing = inspected.get("unavailable") or (inspected.get("next") if inspected.get("staged") else None) or "%s is deleted" % built_as
        told = said.get("gizmoID") or said.get("done") or said.get("unparsed") or ""
        return COULD_NOT_BUILD, "nothing is installed as %s (%s)%s" % (
            built_as, missing.split("\n")[0][:160], "; the harness said: " + told if told else "")
    workspace = mcp.call("workspace_inspect")
    seen = observe(inspected["manifest"], workspace, inspected.get("enabled", True))
    result["observed"] = seen
    found = differences(case["built"], seen)
    result["differences"] = found
    if found:
        return SHAPE_DIFFERS, "; ".join(found)
    return BUILT, ""


def reconnect(mcp):
    """A fresh connection per case: a dev may restart Gizmate between cases,
    and an old socket would fail every check after it."""
    mcp.close()
    for attempt in range(6):
        try:
            return MCP()
        except MCPError:
            time.sleep(5)
    return MCP()


# MARK: Cleanup


def delete_eval_gizmos(mcp):
    deleted, failed = [], []
    for entry in mcp.call("gizmos_list")["gizmos"]:
        gizmo_id = entry.get("id", "")
        if not gizmo_id.startswith("eval."):
            continue
        last = ""
        for attempt in range(3):
            try:
                inspected = mcp.call("gizmos_inspect", {"gizmoID": gizmo_id})
                # Nobody restores an eval gizmo: purge, or every run leaves
                # tombstones in the person's library for a week.
                mcp.call("gizmos_delete", {"gizmoID": gizmo_id,
                                           "expectedActiveRevision": inspected["activeRevision"],
                                           "expectedWorkspaceRevision": int(inspected["workspaceRevision"]),
                                           "purge": True})
                deleted.append(gizmo_id)
                break
            except ToolError as error:
                last = str(error)
        else:
            failed.append({"gizmoID": gizmo_id, "error": last[:300]})
    return deleted, failed


def installed_ids(mcp):
    return {entry["id"] for entry in mcp.call("gizmos_list")["gizmos"] if not entry.get("unavailable")}


def apply_one(mcp, operations):
    workspace = mcp.call("workspace_inspect")
    return mcp.call("workspace_apply", {"expectedRevision": workspace["revision"], "operations": operations})


def slot(workspace, path, index):
    slots = workspace["ring"]["slots"]
    if path:
        folder = next((folder for folder in workspace["ring"]["folders"] if folder["id"] == path[-1]), None)
        if folder is None:
            return None
        slots = folder["slots"]
    return slots[index] if index < len(slots) else {"kind": "empty"}


def ring_slots_of(workspace, item):
    """Every ring slot holding this gizmo or folder, as (path, index)."""
    found = [([], index) for index, held in enumerate(workspace["ring"]["slots"])
             if held.get("kind") == item["kind"] and held.get("id") == item["id"]]
    for path in folder_paths(workspace).values():
        folder = next(folder for folder in workspace["ring"]["folders"] if folder["id"] == path[-1])
        found += [(path, index) for index, held in enumerate(folder["slots"])
                  if held.get("kind") == item["kind"] and held.get("id") == item["id"]]
    return found


def folder_paths(workspace):
    """Every folder a person can reach, by id, with its path from the root."""
    folders = {folder["id"]: folder for folder in workspace["ring"]["folders"]}
    paths = {}

    def walk(slots, path):
        for item in slots:
            if item.get("kind") == "folder" and item["id"] in folders and item["id"] not in paths and len(path) < 2:
                paths[item["id"]] = path + [item["id"]]
                walk(folders[item["id"]]["slots"], path + [item["id"]])

    walk(workspace["ring"]["slots"], [])
    return paths


def put_back(mcp, baseline, installed_before, deleted_by_harness=()):
    """Everything of the person's the eval took off the ring or an edge goes
    back where it was, when that place is free again. What cannot go back is
    named, never guessed at."""
    restored, not_restored = [], []
    installed = installed_ids(mcp)
    gone = sorted(gizmo_id for gizmo_id in installed_before - installed if not gizmo_id.startswith("eval."))
    for gone_id in gone:
        by = "by a harness" if gone_id in deleted_by_harness else "while the eval ran, by no harness (another pane or the person)"
        not_restored.append("%s was deleted %s; gizmos_restore brings it back" % (gone_id, by))

    # A folder's path from the root: a folder inside More is at [More, it].
    paths = folder_paths(baseline)
    entries = [([], index, item) for index, item in enumerate(baseline["ring"]["slots"])]
    for folder in baseline["ring"]["folders"]:
        if folder["id"] in paths:
            entries += [(paths[folder["id"]], index, item) for index, item in enumerate(folder["slots"])]
    for path, index, item in entries:
        if item.get("kind") not in ("gizmo", "folder") or item["id"].startswith(("eval.", "eval-")):
            continue
        workspace = mcp.call("workspace_inspect")
        gizmos, folders = ring_reach(workspace)
        current = slot(workspace, path, index)
        if current is not None and current.get("kind") == item["kind"] and current.get("id") == item["id"]:
            continue
        if item["kind"] == "gizmo" and item["id"] not in installed:
            continue
        if item["kind"] == "folder" and (item["id"] in folders
                                         or item["id"] not in {folder["id"] for folder in workspace["ring"]["folders"]}):
            continue
        where = "/".join(path + [str(index)])
        if current is None or current.get("kind") != "empty":
            not_restored.append("%s (ring %s now holds %s)" % (item["id"], where, (current or {}).get("id", "no folder")))
            continue
        # A gizmo a harness moved elsewhere on the ring (into another folder,
        # another slot) leaves there as it comes home: being reachable is not
        # being where the person put it. An edge is a separate place and is
        # put back below; a gizmo can live on both.
        moved = [{"op": "setRingSlot", "path": elsewhere, "index": at, "item": {"kind": "empty"}}
                 for elsewhere, at in ring_slots_of(workspace, item) if (elsewhere, at) != (path, index)]
        apply_one(mcp, moved + [{"op": "setRingSlot", "path": path, "index": index, "item": item}])
        restored.append("%s to ring %s" % (item["id"], where))

    for edge in ("top", "left", "right"):
        for position, gizmo_id in enumerate(baseline["edges"].get(edge, [])):
            if gizmo_id.startswith("eval.") or gizmo_id not in installed:
                continue
            edges = mcp.call("workspace_inspect")["edges"]
            if gizmo_id in edges[edge]:
                continue
            if edge == "top" and edges["top"]:
                not_restored.append("%s (the top edge now holds %s)" % (gizmo_id, edges["top"][0]))
                continue
            # A harness that took its edge (the top holds one gizmo) may have
            # moved it to another to keep it reachable; it still goes home.
            operations = [{"op": "setEdge", "edge": other, "gizmoIDs": [item for item in edges[other] if item != gizmo_id]}
                          for other in ("top", "left", "right") if other != edge and gizmo_id in edges[other]]
            current = edges[edge]
            operations.append({"op": "setEdge", "edge": edge, "gizmoIDs": current[:position] + [gizmo_id] + current[position:]})
            dismissal = baseline["edges"].get("dismissalByGizmo", {}).get(gizmo_id)
            if dismissal:
                operations.append({"op": "setDismissal", "gizmoID": gizmo_id, "dismissal": dismissal})
            apply_one(mcp, operations)
            restored.append("%s to the %s edge" % (gizmo_id, edge))
    return restored, not_restored


def cleanup(mcp, baseline=None, installed_before=None, deleted_by_harness=()):
    deleted, failed = delete_eval_gizmos(mcp)
    workspace = mcp.call("workspace_inspect")
    removed, kept = [], []
    for folder in workspace["ring"]["folders"]:
        if not folder["id"].startswith("eval-"):
            continue
        holds = [item["id"] for item in folder["slots"] if item.get("kind") != "empty"]
        if holds and baseline is not None:
            # A harness filed the person's gizmos into its folder; they leave
            # it, and put_back returns each to the slot it had.
            apply_one(mcp, [{"op": "setRingSlot", "path": path, "index": index, "item": {"kind": "empty"}}
                            for path in [folder_paths(workspace).get(folder["id"], [folder["id"]])]
                            for index, item in enumerate(folder["slots"]) if item.get("kind") != "empty"])
            holds = []
        if holds:
            kept.append({"folder": folder["id"], "holds": holds})
        else:
            apply_one(mcp, [{"op": "removeFolder", "id": folder["id"]}])
            removed.append(folder["id"])
    report = {"deleted": deleted, "failed": failed, "foldersRemoved": removed, "foldersKept": kept}
    if baseline is not None:
        report["putBack"], report["notPutBack"] = put_back(mcp, baseline, installed_before, deleted_by_harness)
    return report


# MARK: Report


def summary_line(result):
    calls = result.get("calls") or {}
    count = "%d calls (%d failed)" % (calls.get("total", 0), calls.get("failed", 0)) if calls.get("total") is not None else (
        "not run" if result["verdict"] == SKIPPED else "calls unknown")
    return "%-24s %-26s %-20s %5ds  %s" % (result["verdict"], result["id"], count, result.get("seconds", 0),
                                           result.get("reason") or "")


def write_report(report):
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "report.json")
    with open(path + ".tmp", "w") as handle:
        json.dump(report, handle, indent=2, ensure_ascii=False)
    os.replace(path + ".tmp", path)


def git_head():
    try:
        return subprocess.check_output(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], text=True).strip()
    except Exception:
        return None


def interrupt(signum, frame):
    raise KeyboardInterrupt


def main(argv):
    # A killed task or a closed terminal cleans up like Ctrl-C does.
    signal.signal(signal.SIGTERM, interrupt)
    signal.signal(signal.SIGHUP, interrupt)
    cases, mcp, unavailable = preconditions(argv)
    os.makedirs(OUT, exist_ok=True)
    report = {"startedAt": now(), "runID": RUN_ID, "harness": HARNESS, "model": MODEL, "timeoutSeconds": TIMEOUT_SECONDS,
              "unavailable": unavailable,
              "commit": git_head(), "filter": argv or None, "cases": []}
    say("stranger-eval: %d case(s) through %s%s, %d s each at most" % (
        len(cases), HARNESS, " (%s)" % MODEL if MODEL else "", TIMEOUT_SECONDS))
    # A run killed outright (out of memory, a closed terminal) cleaned up
    # nothing; its baseline is still on disk and puts the person's things back.
    unfinished = os.path.join(OUT, "baseline.json")
    try:
        if os.path.exists(unfinished):
            with open(unfinished) as handle:
                earlier = json.load(handle)
            leftover = cleanup(mcp, earlier["workspace"], set(earlier["installed"]))
        else:
            leftover = cleanup(mcp)
        baseline = mcp.call("workspace_inspect")
        installed_before = installed_ids(mcp)
    except (MCPError, ToolError) as error:
        refuse("could not clear what an earlier run left: %s" % error)
    with open(unfinished, "w") as handle:
        json.dump({"workspace": baseline, "installed": sorted(installed_before)}, handle)
    if leftover["deleted"] or leftover.get("putBack"):
        say("cleared what an earlier run left: %d eval gizmo(s)%s" % (len(leftover["deleted"]), "".join(
            "; put back " + entry for entry in leftover.get("putBack", []))))
    report["leftFromEarlier"] = leftover
    for case in cases:
        for stale in (case["id"], case["id"] + ".first"):
            shutil.rmtree(os.path.join(OUT, stale), ignore_errors=True)
    interrupted = False
    try:
        for index, case in enumerate(cases, 1):
            reason = skip_reason(case, unavailable)
            if reason:
                # Nothing a harness does on this copy can build it; that
                # grades the copy, not the model (a swift run build has no
                # Calendar usage description).
                result = {"id": case["id"], "gizmoID": case_gizmo_id(case), "request": case["request"], "verdict": SKIPPED, "reason": reason}
                report["cases"].append(result)
                write_report(report)
                print(summary_line(result), flush=True)
                continue
            try:
                mcp, result = run_case(mcp, case, index, len(cases))
                # A server gone before the first call leaves no failed call to
                # read it from, only the harness saying so.
                never_connected = not (result.get("calls") or {}).get("total") and DISCONNECTED.search(result.get("reply") or "")
                if (result.get("disconnected") or never_connected) and result["verdict"] != BUILT:
                    # Another pane restarted Gizmate under the harness. That
                    # grades nobody, so the case gets one clean run.
                    say("the MCP connection dropped under %s (Gizmate restarted?); running it again" % case["id"])
                    cleanup(mcp)
                    first = os.path.join(OUT, case["id"])
                    os.rename(first, first + ".first")
                    attempt = dict(result, transcript=os.path.relpath(first + ".first/transcript.jsonl", ROOT))
                    mcp, result = run_case(mcp, case, index, len(cases))
                    result["firstAttempt"] = {key: attempt.get(key) for key in ("verdict", "reason", "calls", "seconds", "transcript")}
            except (MCPError, ToolError) as error:
                # Gizmate restarted or stopped answering under this case; the
                # next one gets a new connection and its own chance.
                result = {"id": case["id"], "request": case["request"], "verdict": NOT_CHECKED,
                          "reason": "the server could not be read: %s" % str(error).split("\n")[0][:200]}
                mcp = reconnect(mcp)
            report["cases"].append(result)
            write_report(report)
            print(summary_line(result), flush=True)
    except KeyboardInterrupt:
        interrupted = True
        say("interrupted; cleaning up")
    finally:
        try:
            mcp = reconnect(mcp)
            deleted_by_harness = {call.get("gizmoID") for result in report["cases"]
                                  for call in (result.get("calls") or {}).get("list", []) if call["tool"] == "gizmos_delete"}
            report["cleanup"] = cleanup(mcp, baseline, installed_before, deleted_by_harness)
            os.remove(unfinished)
        except (MCPError, ToolError) as error:
            report["cleanup"] = {"error": str(error)}
        report["finishedAt"] = now()
        write_report(report)
        mcp.close()

    done = report["cleanup"]
    if "error" in done:
        print("cleanup failed: %s" % done["error"])
    else:
        line = "cleanup: deleted %d eval gizmo(s) and their placements" % len(done["deleted"])
        if done["foldersRemoved"]:
            line += ", removed %d eval folder(s)" % len(done["foldersRemoved"])
        if done.get("putBack"):
            line += ", put back %s" % "; ".join(done["putBack"])
        print(line)
        for problem in done["failed"]:
            print("  not deleted: %s: %s" % (problem["gizmoID"], problem["error"]))
        for kept in done["foldersKept"]:
            print("  kept folder %s, which holds %s" % (kept["folder"], ", ".join(kept["holds"])))
        for problem in done.get("notPutBack", []):
            print("  not put back: %s" % problem)
    built = sum(1 for result in report["cases"] if result["verdict"] == BUILT)
    skipped = sum(1 for result in report["cases"] if result["verdict"] == SKIPPED)
    ran = len(report["cases"]) - skipped
    print("%d of %d built%s; report: %s" % (built, ran, ", %d skipped" % skipped if skipped else "",
                                            os.path.relpath(os.path.join(OUT, "report.json"), os.getcwd())))
    if interrupted:
        return 130
    # Only a case that could run can fail the eval.
    return 0 if built == len(cases) - skipped else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
