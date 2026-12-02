#!/usr/bin/env python3
"""PROTOTYPE: does a stranger's agent build a web gizmo from ~/Gizmos/README.md alone?

    python3 Scripts/web-gizmo-eval.py word-char-count tally ...   # case slugs from stranger-eval/cases.json
    JOBS=4 python3 Scripts/web-gizmo-eval.py                      # every case in DEFAULT

Each case: one `claude -p` in an empty directory, no MCP server, told only
where the README is. It builds ~/Gizmos/eval-<slug>/. Grading is by reading
the result (.build/web-eval/<slug>/: transcript, reply, the gizmo's log and
preview), not by this script: it only says who ended BUILT.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GIZMOS = os.path.expanduser("~/Gizmos")
OUT = os.path.join(ROOT, ".build", "web-eval")
DEFAULT = [
    "word-char-count",
    "korean-to-clipboard",
    "fix-grammar",
    "read-aloud",
    "table-to-csv",
    "copied-today",
    "tally",
    "downloads-biggest",
    "pomodoro",
    "cpu-memory",
    "dark-mode-toggle",
    "video-downloader",
    "screenshot-grid-draw",
    "weather-today",
    "screen-guide",
]

SYSTEM_PROMPT = """\
You are the coding agent of a person who uses Gizmate on this Mac, and they have just asked you \
for something. Gizmate runs the tools in ~/Gizmos, and ~/Gizmos/README.md is all there is to know about it.

- Learn Gizmate only from ~/Gizmos/README.md, the gizmos Gizmate ships in ~/Gizmos (read them \
as examples, do not change them), and what Gizmate writes into a gizmo's .gizmate folder. Do not \
read Gizmate's source code or repository, and do not search the web about Gizmate.
- Build it end to end in ~/Gizmos/{id}/ (exactly this id), on the ring or the edge the request \
names (the ring when it names no place), and check it the way the README says.
- Nobody will answer a question in this session. When the request leaves a choice open, choose \
what a careful agent would and say what you chose.
- If it cannot be built as asked, stop and say so rather than delivering half of it.

End your reply with exactly one line:
BUILT {id} ON <ring|top|left|right|background>
or:
COULD NOT BUILD: <the reason>"""


def run(case):
    slug = case["id"].removeprefix("eval.")
    gizmo_id = "eval-" + slug
    shutil.rmtree(os.path.join(GIZMOS, gizmo_id), ignore_errors=True)
    out = os.path.join(OUT, slug)
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    workdir = tempfile.mkdtemp(prefix="web-eval-")
    command = [
        "claude",
        "-p",
        "--output-format",
        "stream-json",
        "--verbose",
        "--strict-mcp-config",
        "--tools",
        "Bash,Read,Write,Edit,Glob,Grep",
        "--allowedTools",
        "Bash,Read,Write,Edit,Glob,Grep",
        "--permission-mode",
        "dontAsk",
        "--setting-sources",
        "local",
        "--no-session-persistence",
        "--add-dir",
        GIZMOS,
        "--append-system-prompt",
        SYSTEM_PROMPT.format(id=gizmo_id),
    ]
    if os.environ.get("MODEL"):
        command += ["--model", os.environ["MODEL"]]
    with open(os.path.join(out, "transcript.jsonl"), "w") as transcript:
        try:
            subprocess.run(
                command,
                input=case["request"],
                text=True,
                cwd=workdir,
                stdout=transcript,
                stderr=subprocess.STDOUT,
                timeout=int(os.environ.get("TIMEOUT_SECONDS", 900)),
            )
        except subprocess.TimeoutExpired:
            pass
    reply = ""
    for line in open(os.path.join(out, "transcript.jsonl")):
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") == "result":
            reply = event.get("result") or ""
    open(os.path.join(out, "reply.md"), "w").write(reply)
    built = os.path.isdir(os.path.join(GIZMOS, gizmo_id))
    if built:
        shutil.copytree(
            os.path.join(GIZMOS, gizmo_id),
            os.path.join(out, "gizmo"),
            dirs_exist_ok=True,
        )
    last = (reply.strip().splitlines() or ["(no reply)"])[-1]
    print(f"{slug:24} {'folder' if built else 'no folder':10} {last}", flush=True)
    return slug, last


def main():
    cases = {
        c["id"].removeprefix("eval."): c
        for c in json.load(
            open(os.path.join(ROOT, "Scripts/stranger-eval/cases.json"))
        )["cases"]
    }
    wanted = sys.argv[1:] or DEFAULT
    with ThreadPoolExecutor(int(os.environ.get("JOBS", 4))) as pool:
        list(pool.map(run, [cases[s] for s in wanted]))


if __name__ == "__main__":
    main()
