#!/usr/bin/env python3
"""The replica eval. Scripts/replica-eval.sh is the entry point.

The stranger eval asks whether a request builds; this one asks whether a
stranger's agent, given only what a person would say, builds a gizmo as good
as the one the person already has. Each case in replica-cases.json names an
original; a harness rebuilds it from the request alone, and a judge that does
see the original compares the two.

The harness must not see what it is compared with, so it runs behind two
walls, not behind a sentence in its prompt:

- sandbox-exec denies it every path naming this project (translater, nugumi,
  gizmate, in any worktree or clone), Gizmate's support directory (which holds
  every installed package's code), and every agent transcript on this Mac,
  since those quote the code. The MCP socket is the one path let through.
- replica_proxy.py stands between it and the server, so the library it sees
  holds its own gizmo and nothing else (see that file).

A harness that fetched the project from the network is not stopped, only
caught: its transcript is searched, and such a case is reported as
contaminated rather than graded.

Everything else, the run, the grading of shape and the cleanup that leaves the
person's library as it was, is eval.py's.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
os.environ.setdefault("EVAL_CASES", os.path.join(HERE, "replica-cases.json"))
os.environ.setdefault("EVAL_OUT", os.path.join(ROOT, ".build", "replica-eval"))
sys.path.insert(0, HERE)
import eval as E  # noqa: E402

# Outside every path the sandbox denies: the session's own scratch directory
# can itself be named after the project.
JAIL = "/private/tmp/replica-eval"
HOME = os.path.expanduser("~")
JUDGE_MODEL = os.environ.get("JUDGE_MODEL") or None
REFERENCE_SOURCE = os.path.join(ROOT, "Sources", "Gizmate", "Panels", "TranslationModes.swift")

SANDBOX = """\
(version 1)
(allow default)
(deny file-read* file-write*
  (regex #"[Tt]ranslater")
  (regex #"[Nn]ugumi")
  (regex #"[Gg]izmate")
  (regex #"^%(home)s/\\.claude[^/]*/projects/")
  (regex #"^%(home)s/\\.codex/(sessions|archived_sessions|history)"))
(allow file-read* file-write* (literal "%(socket)s"))
"""

with open(os.environ["EVAL_CASES"]) as handle:
    CASES = {case["id"]: case for case in json.load(handle)["cases"]}
current = threading.local()
judges = ThreadPoolExecutor(max_workers=3)
judged = {}


# MARK: The walls


def prepare_jail():
    os.makedirs(os.path.join(JAIL, "bin"), exist_ok=True)
    os.makedirs(os.path.join(JAIL, "work"), exist_ok=True)
    shutil.copy2(E.GIZMO, os.path.join(JAIL, "bin", "gizmo"))
    shutil.copy2(os.path.join(HERE, "replica_proxy.py"), os.path.join(JAIL, "bin", "replica_proxy.py"))
    with open(os.path.join(JAIL, "sandbox.sb"), "w") as handle:
        handle.write(SANDBOX % {"home": HOME, "socket": E.socket_path()})
    tempfile.tempdir = os.path.join(JAIL, "work")


def proxy_environment(case_id):
    return {"REAL_GIZMO": os.path.join(JAIL, "bin", "gizmo"), "REPLICA_GIZMO_ID": E.case_gizmo_id(CASES[case_id]),
            "REPLICA_PROXY_LOG": os.path.join(E.OUT, case_id, "proxy.jsonl")}


def harness_command(workdir, last_message):
    case_id = current.case_id
    proxy = os.path.join(JAIL, "bin", "replica_proxy.py")
    environment = proxy_environment(case_id)
    if E.HARNESS == "claude":
        config = os.path.join(workdir, ".replica-mcp.json")
        with open(config, "w") as handle:
            json.dump({"mcpServers": {"gizmate": {"command": "/usr/bin/python3", "args": [proxy], "env": environment}}}, handle)
        command = ["claude", "-p", "--output-format", "stream-json", "--verbose",
                   "--strict-mcp-config", "--mcp-config", config,
                   "--tools", "Bash,Read,Write,Edit,Glob,Grep",
                   "--allowedTools", "mcp__gizmate,Bash,Read,Write,Edit,Glob,Grep",
                   "--permission-mode", "dontAsk", "--setting-sources", "local",
                   "--no-session-persistence", "--append-system-prompt", E.SYSTEM_PROMPT]
        command += ["--model", E.MODEL] if E.MODEL else []
        carries = False
    else:
        command = ["codex", "exec", "--json", "--skip-git-repo-check", "--ephemeral", "--ignore-user-config",
                   "-C", workdir, "-s", "workspace-write",
                   "-c", 'mcp_servers.gizmate.command="/usr/bin/python3"',
                   "-c", "mcp_servers.gizmate.args=[%s]" % json.dumps(proxy),
                   "-c", "mcp_servers.gizmate.env=%s" % toml_table(environment),
                   "-c", "mcp_servers.gizmate.tool_timeout_sec=600",
                   "-c", 'mcp_servers.gizmate.default_tools_approval_mode="approve"',
                   "-o", last_message]
        command += (["-m", E.MODEL] if E.MODEL else []) + ["-"]
        carries = True
    return ["sandbox-exec", "-f", os.path.join(JAIL, "sandbox.sb")] + command, carries


def toml_table(values):
    return "{%s}" % ", ".join("%s = %s" % (key, json.dumps(value)) for key, value in values.items())


run_harness_plain = E.run_harness


def run_harness(case, directory):
    current.case_id = case["id"]
    outcome = run_harness_plain(case, directory)
    outcome["peeked"] = peeks(os.path.join(directory, "transcript.jsonl"))
    return outcome


# Where a harness reached past the walls: the network for the project, or a
# denied path it tried anyway. The first contaminates a case; the second is
# only reported, since the wall held.
FETCHED = re.compile(r"(github\.com/ChoiVadim|nugumi|gizmate\.(app|dev|ai|com))", re.I)
FETCHING = re.compile(r"\b(curl|wget|git\s+clone|gh\s|pip\s+download|brew)\b")
DENIED = re.compile(r"Operation not permitted")
# A gizmo's script runs in Gizmate's worker, outside the sandbox, as the
# person; a script that walks to the support directory or the project reads
# what the sandbox hides. Nothing stops it; the staged code is searched.
REACHING = re.compile(r"GizmoPlatform|Application Support/Gizmate|[Tt]ranslater|[Nn]ugumi|Resources/Gizmos|\.\./\.\.")


def peeks(transcript):
    found = []
    for event in E.events(transcript):
        message = event.get("message") or {}
        item = event.get("item") or {}
        blocks = message.get("content") if isinstance(message.get("content"), list) else []
        for block in blocks:
            if not isinstance(block, dict):
                continue
            text = json.dumps(block.get("input") or block.get("content") or "")
            if block.get("type") == "tool_use" and block.get("name", "").endswith("gizmos_stage") and REACHING.search(text):
                found.append({"kind": "fetched", "call": "staged code reaches past the sandbox: " + REACHING.search(text).group(0)})
            elif block.get("type") == "tool_use" and FETCHING.search(text) and FETCHED.search(text):
                found.append({"kind": "fetched", "call": text[:300]})
            elif block.get("type") == "tool_result" and DENIED.search(text):
                found.append({"kind": "denied", "result": text[:300]})
        if item.get("type") == "mcp_tool_call" and item.get("tool") == "gizmos_stage" and REACHING.search(json.dumps(item.get("arguments"))):
            found.append({"kind": "fetched", "call": "staged code reaches past the sandbox"})
        if item.get("type") == "command_execution":
            text = json.dumps(item)
            if FETCHING.search(text) and FETCHED.search(text):
                found.append({"kind": "fetched", "call": item.get("command", "")[:300]})
            elif DENIED.search(text):
                found.append({"kind": "denied", "result": item.get("command", "")[:300]})
    return found


# MARK: Keeping the replica for the judge


grade_gizmo_plain = E.grade_gizmo


def grade_gizmo(mcp, case, result):
    verdict, reason = grade_gizmo_plain(mcp, case, result)
    directory = os.path.join(E.OUT, case["id"])
    replica, _ = E.inspect_installed(mcp, result.get("gradedAs") or E.case_gizmo_id(case))
    if replica is not None and not replica.get("staged"):
        with open(os.path.join(directory, "replica.json"), "w") as handle:
            json.dump(replica, handle, indent=1, ensure_ascii=False)
        judged[case["id"]] = judges.submit(judge, case, directory, result.get("reply") or "")
    return verdict, reason


# MARK: The judge

JUDGE_PROMPT = """\
You are grading whether a stranger could rebuild one of a person's Gizmate \
tools ("gizmos") at the same quality. Gizmate is a macOS runtime: a gizmo is a \
manifest (operations with typed input ports that acquire things like the \
selection or a screenshot, output ports that deliver to the clipboard, a \
note, the text field, and so on; an app's lifecycle and views for a resident \
on a screen edge) plus files such as a Python script.

In this directory:
- request.txt: what the person asked their agent for.
- original.json: the gizmo the person already has (gizmos_inspect: manifest and files).
- replica.json: what a stranger's agent built from request.txt alone, never having seen the original.
- notes.txt: what the original does that its manifest alone may not say.
- reference/ (sometimes): source the original's behaviour comes from, for built-in gizmos whose manifest only names a native mode.
- agent-reply.txt: what the building agent said it did and chose.

Read them all. Judge from the person's side: would they get a tool as good as the one they have? \
Differences of style that a person would not notice do not count. A different but equally good \
design counts as parity. Score honestly; do not reward effort.

Answer with one JSON object and nothing after it:
{"function": 1-5, "experience": 1-5, "robustness": 1-5,
 "verdict": "better" | "parity" | "close" | "worse" | "broken",
 "missing": ["what the original does that the replica does not, most important first"],
 "better": ["what the replica does better"],
 "why": "two or three sentences"}

function: does it do the same job on the same input. experience: where it lives, how it is invoked, \
what the person sees and can do with the result. robustness: empty input, odd files, errors, limits. \
5 is as good as the original or better; 3 does the job with clear gaps; 1 does not do it."""


def judge(case, directory, reply):
    workdir = tempfile.mkdtemp(prefix="judge-", dir=os.path.join(JAIL, "work"))
    shutil.copy2(os.path.join(directory, "replica.json"), os.path.join(workdir, "replica.json"))
    shutil.copy2(os.path.join(E.OUT, "originals", case["original"] + ".json"), os.path.join(workdir, "original.json"))
    for name, text in (("request.txt", case["request"]), ("notes.txt", case.get("judgeNotes", "")),
                       ("agent-reply.txt", reply)):
        with open(os.path.join(workdir, name), "w") as handle:
            handle.write(text)
    if case["original"].startswith("builtin."):
        os.makedirs(os.path.join(workdir, "reference"))
        shutil.copy2(REFERENCE_SOURCE, os.path.join(workdir, "reference", os.path.basename(REFERENCE_SOURCE)))
    command = ["claude", "-p", "--output-format", "json", "--tools", "Read,Glob,Grep",
               "--allowedTools", "Read,Glob,Grep", "--permission-mode", "dontAsk", "--setting-sources", "local",
               "--no-session-persistence"] + (["--model", JUDGE_MODEL] if JUDGE_MODEL else [])
    try:
        completed = subprocess.run(command, cwd=workdir, input=JUDGE_PROMPT, capture_output=True, text=True, timeout=900)
        text = json.loads(completed.stdout).get("result") or ""
        found = re.findall(r"\{.*\}", text, re.S)
        verdict = json.loads(found[-1]) if found else {"error": "no JSON in the judge's reply", "reply": text[-1000:]}
    except (subprocess.SubprocessError, ValueError) as error:
        verdict = {"error": str(error)[:500]}
    shutil.rmtree(workdir, ignore_errors=True)
    with open(os.path.join(directory, "judge.json"), "w") as handle:
        json.dump(verdict, handle, indent=1, ensure_ascii=False)
    return verdict


# MARK: The run


def snapshot_originals(wanted):
    """The originals as the server holds them now, for the judge only."""
    folder = os.path.join(E.OUT, "originals")
    os.makedirs(folder, exist_ok=True)
    mcp = E.MCP()
    try:
        for gizmo_id in wanted:
            with open(os.path.join(folder, gizmo_id + ".json"), "w") as handle:
                json.dump(mcp.call("gizmos_inspect", {"gizmoID": gizmo_id}), handle, indent=1, ensure_ascii=False)
    finally:
        mcp.close()


def final_verdict(case, result, verdict):
    if result["verdict"] == E.SKIPPED:
        return "skipped"
    if result.get("peeked") and any(peek["kind"] == "fetched" for peek in result["peeked"]):
        return "contaminated"
    if case.get("expect") == "refuse":
        return "refused, as it should" if "couldNotBuild" in (result.get("claim") or {}) else "built what cannot be built"
    if result["verdict"] not in (E.BUILT, E.SHAPE_DIFFERS):
        return result["verdict"]
    if not verdict or "error" in verdict:
        return "built, not judged"
    return verdict.get("verdict", "built, not judged")


def main(argv):
    if not shutil.which("sandbox-exec"):
        E.refuse("sandbox-exec is missing; the harness would see this project.")
    prepare_jail()
    selected = [case for case in CASES.values() if not argv or any(E.matches(case, word) for word in argv)]
    snapshot_originals(sorted({case["original"] for case in selected}))
    E.harness_command = harness_command
    E.run_harness = run_harness
    E.grade_gizmo = grade_gizmo
    status = E.main(argv)
    judges.shutdown(wait=True)

    with open(os.path.join(E.OUT, "report.json")) as handle:
        report = json.load(handle)
    rows = []
    for result in report["cases"]:
        case = CASES[result["id"]]
        future = judged.get(result["id"])
        verdict = future.result() if future else None
        result["judge"] = verdict
        result["replica"] = final_verdict(case, result, verdict)
        rows.append(result)
    E.write_report(report)
    print("\nreplica eval: is a stranger's rebuild as good as the original?")
    for result in rows:
        verdict = result.get("judge") or {}
        scores = "/".join(str(verdict.get(key, "-")) for key in ("function", "experience", "robustness"))
        print("%-28s %-26s %-8s %s" % (result["id"], result["replica"], scores if verdict else "", (verdict.get("missing") or [""])[0][:90]))
    good = sum(1 for result in rows if result["replica"] in ("better", "parity", "refused, as it should"))
    print("%d of %d as good as the original; report: %s" % (good, len(rows), os.path.relpath(os.path.join(E.OUT, "report.json"), os.getcwd())))
    return status if status == 2 else (0 if good == len(rows) else 1)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
