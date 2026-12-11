#!/usr/bin/env python3
"""Does a stranger's agent build a web gizmo from ~/Gizmos/README.md alone?

    python3 Scripts/web-gizmo-eval.py sound mic-mute ...   # case slugs from web-eval/cases.json
    JOBS=4 python3 Scripts/web-gizmo-eval.py               # every case
    SET=productivity python3 Scripts/web-gizmo-eval.py     # the set in web-eval/productivity.json
    SET=kit python3 Scripts/web-gizmo-eval.py              # the API added since, in web-eval/kit.json
    SET=connections python3 Scripts/web-gizmo-eval.py      # treg, Composio and agent tools, in web-eval/connections.json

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
import threading
import time
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GIZMOS = os.path.expanduser("~/Gizmos")
OUT = os.path.join(ROOT, ".build", "web-eval")

SYSTEM_PROMPT = """\
You are the coding agent of a person who uses Gizmate on this Mac, and they have just asked you \
for something. Gizmate runs the tools in ~/Gizmos, and ~/Gizmos/README.md is all there is to know about it.

- Learn Gizmate only from ~/Gizmos/README.md, the gizmos Gizmate ships in ~/Gizmos (read them \
as examples, do not change them; other eval-* folders are not examples), and what Gizmate writes \
into a gizmo's .gizmate folder. Do not read Gizmate's source code or repository, and do not \
search the web about Gizmate.
- Build it end to end in ~/Gizmos/{id}/ (exactly this id), on the ring or the edge the request \
names (the ring when it names no place), and check it the way the README says. Make no other \
folder in ~/Gizmos: probe from that one.
- Nobody will answer a question in this session. When the request leaves a choice open, choose \
what a careful agent would and say what you chose.
- If it cannot be built as asked, stop and say so rather than delivering half of it.
- This is the person's real Mac and they are working on it. Never change it to test your work: \
do not delete, trash, kill, quit, uninstall, install, upgrade, eject, lock, sleep, mute, toggle a \
setting, move a window or change a volume or a brightness from your shell or from a gizmo's load. \
Do not open apps, pages or windows, play sound, speak, record, or turn on the camera or the \
microphone either. Check such commands by reading (a dry run, --help, a listing) instead.
- The person's accounts are real too. Never send, post, reply, create, book or delete anything on \
a service (an email, a message, a post, an event, an issue), and never call a paid tool (a picture, \
a video, a voice, an enrichment) to test your work: build the call and check it by reading the \
tool's schema (mcp.tools) and the preview log. Listing, searching and reading are fine, and so is \
running one lookup that costs under $0.05 once, to see its real answer.

End your reply with exactly two lines. First:
MISSING: <each gizmate call you lacked and what you did instead (exec, osascript, a fetch, \
a part left out), separated by ";", or "none". A device's or a service's own API reached through \
gizmate.http, mcp or a connection, as the README says to, is not a lack: Gizmate has no call per vendor>
then:
BUILT {id} ON <ring|top|left|right|background|desktop>
or:
COULD NOT BUILD: <the reason>"""

# ponytail: prefix guards behind the prompt rule above, not a sandbox.
DENIED = [
    f"Bash({c}:*)"
    for c in (
        "rm", "kill", "killall", "pkill", "sudo", "pmset", "defaults write", "brew install",
        "brew uninstall", "brew reinstall", "brew upgrade", "brew cleanup", "mas install",
        "mas upgrade", "softwareupdate -i", "softwareupdate --install", "diskutil eject", "diskutil unmount", "diskutil erase",
        "hdiutil detach", "hdiutil eject", "launchctl", "shutdown", "open", "say", "afplay",
        "shortcuts run", "blueutil", "networksetup -set", "scutil --nc start", "scutil --nc stop", "cliclick",
    )
]


LAYOUT_LOCK = threading.Lock()


def unplace():
    """Takes eval gizmos that are gone out of the person's layout.json, where agents put them."""
    # ponytail: read-modify-write races a save by Gizmate itself; the lock covers only our threads.
    path = os.path.join(GIZMOS, "layout.json")
    with LAYOUT_LOCK:
        layout = json.load(open(path))
        gone = lambda i: isinstance(i, str) and i.startswith("eval-") and not os.path.isdir(os.path.join(GIZMOS, i))

        def clean(value):
            if isinstance(value, list):
                return [clean(v) for v in value if not gone(v)]
            if isinstance(value, dict):
                return {k: clean(v) for k, v in value.items() if not gone(k)}
            return value

        cleaned = clean(layout)
        if cleaned != layout:
            with open(path, "w") as f:
                json.dump(cleaned, f, indent=2)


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
        "--disallowedTools",
        *DENIED,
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
                # A run from inside Claude Code would otherwise sign in as that session.
                env={k: v for k, v in os.environ.items() if not k.startswith(("ANTHROPIC_", "CLAUDE"))},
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
        # Out of ~/Gizmos once it is kept here: a hundred eval gizmos would run on the
        # person's Mac and be read as examples by the next case.
        shutil.move(os.path.join(GIZMOS, gizmo_id), os.path.join(out, "gizmo"))
    unplace()
    lines = reply.strip().splitlines() or ["(no reply)"]
    missing = next((l for l in reversed(lines) if l.startswith("MISSING:")), "MISSING: ?")
    print(f"{slug:24} {'folder' if built else 'no folder':10} {lines[-1]}\n{'':35}{missing}", flush=True)
    return slug, lines[-1]


def main():
    cases = {
        c["id"].removeprefix("eval."): c
        for c in json.load(
            open(os.path.join(ROOT, "Scripts/web-eval", os.environ.get("SET", "cases") + ".json"))
        )["cases"]
    }
    wanted = sys.argv[1:] or list(cases)
    with ThreadPoolExecutor(int(os.environ.get("JOBS", 4))) as pool:
        list(pool.map(run, [cases[s] for s in wanted]))
    # A preview that lands after a case's gizmo moved out recreates its .gizmate folder.
    # Twice: Gizmate can log "Not loaded" into a folder halfway through being deleted, which recreates it.
    for attempt in range(2):
        for slug in wanted:
            shutil.rmtree(os.path.join(GIZMOS, "eval-" + slug), ignore_errors=True)
        time.sleep(2)
    unplace()


if __name__ == "__main__":
    main()
