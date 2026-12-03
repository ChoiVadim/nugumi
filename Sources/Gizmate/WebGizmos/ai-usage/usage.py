# /// script
# requires-python = ">=3.12"
# ///
"""How much Claude Code, Codex and Cursor were used lately, from the logs they keep on this Mac.

usage.py [DAYS] prints JSON. It only reads: the logs are opened read-only, Cursor's
database in immutable mode. Claude Code and Codex logs run to gigabytes, so each file's
per-day totals are cached in .gizmate/data/cache.json with the byte offset reached: a file
that grew is read on from there, an unchanged one not at all.

Per tool and per local day: tokens (input + output + cache), prompts the person sent,
sessions, active time (10-minute slots with any activity) and tokens per model.
"""

import json
import os
import re
import sqlite3
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path

HOME = Path.home()
DATA = Path(__file__).resolve().parent / ".gizmate" / "data"
CACHE = DATA / "cache.json"
CACHE_VERSION = 1
SLOT = 600  # seconds: active time is counted in 10-minute slots

CLAUDE_DIRS = [HOME / ".claude" / "projects", HOME / ".config" / "claude" / "projects"]
CODEX_DIRS = [HOME / ".codex" / "sessions", HOME / ".codex" / "archived_sessions"]
CURSOR_DB = HOME / "Library/Application Support/Cursor/User/globalStorage/state.vscdb"

# The logs are read with regexes on raw bytes, not parsed as JSON: it is many times faster.
TS = re.compile(rb'"timestamp":"([^"]+)"')
NUM = lambda key: re.compile(rb'"' + key + rb'":(\d+)')
R_IN, R_OUT = NUM(b"input_tokens"), NUM(b"output_tokens")
R_CW, R_CR = NUM(b"cache_creation_input_tokens"), NUM(b"cache_read_input_tokens")
R_CACHED = NUM(b"cached_input_tokens")
R_MSGID = re.compile(rb'"message":\{"(?:[^"]*":"[^"]*",")*?id":"([^"]+)"')
R_MODEL = re.compile(rb'"model":"([^"]+)"')


def parse_ts(raw):
    try:
        s = raw.decode() if isinstance(raw, bytes) else raw
        return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
    except Exception:
        return None


def bucket(days, ts):
    """The day's totals for a moment, marking its 10-minute slot as active."""
    d = days.setdefault(
        datetime.fromtimestamp(ts).strftime("%Y-%m-%d"),
        {"tok": 0, "out": 0, "prompts": 0, "slots": [], "models": {}},
    )
    slot, slots = int(ts // SLOT), d["slots"]
    if not slots or (
        slots[-1] != slot and slot not in slots
    ):  # most lines land in the last slot
        slots.append(slot)
    return d


def add_tokens(days, ts, model, i, o, c):
    d = bucket(days, ts)
    total = i + o + c
    d["tok"] += total
    d["out"] += o
    if model:
        d["models"][model] = d["models"].get(model, 0) + total


def last_match(regex, text):
    found = None
    for found in regex.finditer(text):
        pass
    return found.group(1) if found else None


def first_int(regex, text):
    m = regex.search(text)
    return int(m.group(1)) if m else 0


# Claude Code: ~/.claude/projects/<project>/<session>.jsonl (+ <session>/subagents/*.jsonl)


def read_claude(path, entry):
    state = entry["state"]
    pending = state.get("pending")
    with open(path, "rb") as f:
        f.seek(entry["offset"])
        for line in f:
            if not line.endswith(b"\n"):
                break  # a line still being written: read it next time
            entry["offset"] += len(line)
            if b'"type":"assistant"' in line and b'"usage":' in line:
                u_at = line.rfind(b'"usage":')
                usage = line[u_at : u_at + 1200]
                ts = parse_ts(last_match(TS, line[u_at:]) or b"")
                if ts is None:
                    continue
                mid = R_MSGID.search(line[:600])
                mid = mid.group(1).decode() if mid else None
                model = R_MODEL.search(line[:600])
                model = model.group(1).decode() if model else None
                if model == "<synthetic>":
                    continue
                u = [
                    first_int(R_IN, usage),
                    first_int(R_OUT, usage),
                    first_int(R_CW, usage) + first_int(R_CR, usage),
                ]
                # One API message is logged once per content block with the same id: keep the largest.
                if pending and mid and pending["id"] == mid:
                    pending["u"] = [max(a, b) for a, b in zip(pending["u"], u)]
                    continue
                if pending:
                    add_tokens(
                        entry["days"], pending["ts"], pending["model"], *pending["u"]
                    )
                pending = {"id": mid, "ts": ts, "model": model, "u": u}
                bucket(entry["days"], ts)
            elif b'"type":"user"' in line:
                ts = parse_ts(
                    last_match(TS, line[-400:]) or last_match(TS, line) or b""
                )
                if ts is None:
                    continue
                bucket(entry["days"], ts)
                if (
                    b'"tool_result"' in line
                    or b'"isMeta":true' in line
                    or b'"isSidechain":true' in line[:400]
                ):
                    continue
                try:
                    content = json.loads(line).get("message", {}).get("content")
                except ValueError:
                    continue
                if isinstance(content, list):
                    content = " ".join(
                        b.get("text", "")
                        for b in content
                        if isinstance(b, dict) and b.get("type") == "text"
                    )
                # Commands, their output and interruptions are logged as user lines too.
                if (
                    isinstance(content, str)
                    and content.strip()
                    and not content.lstrip().startswith(
                        (
                            "<command-",
                            "<local-command",
                            "<bash-",
                            "Caveat:",
                            "[Request interrupted",
                        )
                    )
                ):
                    bucket(entry["days"], ts)["prompts"] += 1
    state["pending"] = pending


# Codex: ~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl


def read_codex(path, entry):
    state = entry["state"]
    model = state.get("model")
    with open(path, "rb") as f:
        f.seek(entry["offset"])
        for line in f:
            if not line.endswith(b"\n"):
                break
            entry["offset"] += len(line)
            head = line[:300]
            m = TS.search(head)
            ts = parse_ts(m.group(1)) if m else None
            if ts is None:
                continue
            if b'"type":"turn_context"' in head:
                mm = R_MODEL.search(line)
                if mm:
                    model = mm.group(1).decode()
                bucket(entry["days"], ts)
            elif b'"type":"token_usage_record"' in head:
                state["records"] = True
                at = line.find(b'"usage":')
                usage = line[at : at + 400]
                i, cached, o = (
                    first_int(R_IN, usage),
                    first_int(R_CACHED, usage),
                    first_int(R_OUT, usage),
                )
                add_tokens(entry["days"], ts, model, i - cached, o, cached)
            elif b'"token_count"' in head:
                rl = re.search(
                    rb'"primary":\{"used_percent":([\d.]+),"window_minutes":(\d+),"resets_at":(\d+)',
                    line,
                )
                if rl:
                    state["limit"] = [
                        float(rl.group(1)),
                        int(rl.group(2)),
                        int(rl.group(3)),
                        ts,
                    ]
                # Older logs have cumulative totals only: count the growth.
                if state.get("records"):
                    continue
                at = line.find(b'"total_token_usage":')
                if at < 0:
                    continue
                usage = line[at : at + 400]
                now = [
                    first_int(R_IN, usage),
                    first_int(R_CACHED, usage),
                    first_int(R_OUT, usage),
                ]
                prev = state.get("cum") or [0, 0, 0]
                if now != prev and all(a >= b for a, b in zip(now, prev)):
                    d = [a - b for a, b in zip(now, prev)]
                    add_tokens(entry["days"], ts, model, d[0] - d[1], d[2], d[1])
                state["cum"] = now
            elif b'"type":"event_msg"' in head and (
                b'"type":"task_started"' in line[:400]
                or b'"type":"user_message"' in line[:400]
            ):
                bucket(entry["days"], ts)
                # A turn a subagent started is not a prompt the person sent.
                if b'"user_message"' in line[:400] or not re.search(
                    rb'"parent_turn_id":"', line[:900]
                ):
                    bucket(entry["days"], ts)["prompts"] += 1
            elif b'"type":"response_item"' in head:
                bucket(entry["days"], ts)
    state["model"] = model


def scan(kind, roots, reader, cache, since):
    files = []
    for root in roots:
        if root.is_dir():
            for p in root.rglob("*.jsonl"):
                try:
                    st = p.stat()
                except OSError:
                    continue
                if st.st_mtime >= since:
                    files.append((p, st))
    store = cache.setdefault(kind, {})
    last_save = time.time()
    for p, st in files:
        key = str(p)
        entry = store.get(key)
        if entry and entry["size"] == st.st_size and entry["mtime"] == st.st_mtime:
            continue
        if not entry or st.st_size < entry["offset"]:
            entry = {"offset": 0, "days": {}, "state": {}}
        try:
            reader(p, entry)
        except OSError:
            continue
        entry["size"], entry["mtime"] = st.st_size, st.st_mtime
        entry["sub"] = "/subagents/" in key
        store[key] = entry
        if (
            time.time() - last_save > 20
        ):  # a first reading is long: keep what it has so far
            save_cache(cache)
            last_save = time.time()
    return [store[str(p)] for p, _ in files if str(p) in store]


# Cursor: the editor's chat store (state.vscdb, table cursorDiskKV)


def read_cursor(since):
    days, sessions, last_used = {}, {}, None
    if not CURSOR_DB.exists():
        return None
    try:
        db = sqlite3.connect(f"file:{CURSOR_DB}?mode=ro&immutable=1", uri=True)
        models = {}
        for key, created, updated, model, n in db.execute(
            "select key, json_extract(value,'$.createdAt'), json_extract(value,'$.lastUpdatedAt'),"
            " json_extract(value,'$.modelConfig.modelName'),"
            " json_array_length(json_extract(value,'$.fullConversationHeadersOnly'))"
            " from cursorDiskKV where key like 'composerData:%' and json_valid(value)"
        ):
            cid = key.split(":", 1)[1]
            models[cid] = model
            for t in (created, updated) if n else ():  # an empty chat opened is not use
                if isinstance(t, (int, float)) and t > 0:
                    last_used = max(last_used or 0, t / 1000)
            sessions[cid] = {
                "n": n or 0,
                "created": (created or 0) / 1000,
                "updated": (updated or 0) / 1000,
                "seen": False,
            }
        for key, kind, created, tin, tout in db.execute(
            "select key, json_extract(value,'$.type'), json_extract(value,'$.createdAt'),"
            " json_extract(value,'$.tokenCount.inputTokens'), json_extract(value,'$.tokenCount.outputTokens')"
            " from cursorDiskKV where key like 'bubbleId:%' and json_valid(value)"
        ):
            ts = (
                parse_ts(created)
                if isinstance(created, str)
                else (created / 1000 if isinstance(created, (int, float)) else None)
            )
            if ts is None:
                continue
            last_used = max(last_used or 0, ts)
            cid = key.split(":")[1]
            if ts < since:
                continue
            d = bucket(days, ts)
            if kind == 1:  # the person's message
                d["prompts"] += 1
            add_tokens(days, ts, models.get(cid), tin or 0, tout or 0, 0)
            d.setdefault("sessions", [])
            if cid not in d["sessions"]:
                d["sessions"].append(cid)
            if cid in sessions:
                sessions[cid]["seen"] = True
        # Chats whose messages are not in this table still count by their own times.
        for cid, s in sessions.items():
            if s["seen"] or s["n"] == 0:
                continue
            for t in {s["created"], s["updated"]}:
                if t >= since:
                    d = bucket(days, t)
                    d.setdefault("sessions", [])
                    if cid not in d["sessions"]:
                        d["sessions"].append(cid)
        db.close()
    except sqlite3.Error as e:
        return {"error": f"Cursor's database could not be read: {e}"}
    return {"days": days, "last": last_used}


# The report


def summarize(name, entries, window_days, since, extra):
    """entries: (days, session id or None) per log file."""
    per_day, models, slots, sessions = {}, {}, set(), set()
    for days, sid in entries:
        for day, d in days.items():
            if day < window_days[0]:
                continue
            p = per_day.setdefault(
                day, {"tok": 0, "out": 0, "prompts": 0, "slots": set()}
            )
            p["tok"] += d["tok"]
            p["out"] += d["out"]
            p["prompts"] += d["prompts"]
            s = {x for x in d["slots"] if x * SLOT >= since}
            p["slots"] |= s
            slots |= s
            for m, t in d["models"].items():
                models[m] = models.get(m, 0) + t
            sessions |= set(
                d.get("sessions")
                or ([sid] if sid and (d["prompts"] or d["tok"]) else [])
            )
    daily = [
        {
            "day": day,
            "tokens": per_day.get(day, {}).get("tok", 0),
            "prompts": per_day.get(day, {}).get("prompts", 0),
            "minutes": len(per_day.get(day, {}).get("slots", ())) * SLOT // 60,
        }
        for day in window_days
    ]
    return {
        "name": name,
        "tokens": sum(d["tokens"] for d in daily),
        "output": sum(p["out"] for p in per_day.values()),
        "prompts": sum(d["prompts"] for d in daily),
        "sessions": len(sessions),
        "minutes": len(slots) * SLOT // 60,
        "activeDays": sum(
            1 for d in daily if d["minutes"] or d["tokens"] or d["prompts"]
        ),
        "models": sorted(([m, t] for m, t in models.items() if t), key=lambda x: -x[1])[
            :3
        ],
        "daily": daily,
        **extra,
    }


def latest_day(entries):
    return max((day for days, _ in entries for day in days), default=None)


def load_cache():
    try:
        cache = json.loads(CACHE.read_text())
        if cache.get("version") == CACHE_VERSION:
            return cache
    except (OSError, ValueError):
        pass
    return {"version": CACHE_VERSION}


def save_cache(cache):
    DATA.mkdir(parents=True, exist_ok=True)
    tmp = CACHE.with_suffix(".tmp")
    tmp.write_text(json.dumps(cache, separators=(",", ":")))
    os.replace(tmp, CACHE)


def main():
    window = max(1, min(90, int(sys.argv[1]) if len(sys.argv) > 1 else 30))
    today = datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
    first = today - timedelta(days=window - 1)
    since = first.timestamp()
    window_days = [
        (first + timedelta(days=i)).strftime("%Y-%m-%d") for i in range(window)
    ]

    cache = load_cache()
    # Files untouched for 90 days cannot have anything newer; cached ones beyond that are dropped.
    keep = min(since, (today - timedelta(days=89)).timestamp())
    claude = scan("claude", CLAUDE_DIRS, read_claude, cache, keep)
    codex = scan("codex", CODEX_DIRS, read_codex, cache, keep)
    for kind in ("claude", "codex"):
        cache[kind] = {
            k: v for k, v in cache.get(kind, {}).items() if v.get("mtime", 0) >= keep
        }
    save_cache(cache)

    def with_pending(
        entry,
    ):  # the last message of a file is held back until the next one: count it now
        days = json.loads(json.dumps(entry["days"]))
        if p := entry["state"].get("pending"):
            add_tokens(days, p["ts"], p["model"], *p["u"])
        return days

    # A subagent's log adds its tokens and time to its parent session, not a session of its own.
    claude_entries = [
        (with_pending(e), None if e.get("sub") else id(e)) for e in claude
    ]
    codex_entries = [(e["days"], id(e)) for e in codex]

    limit = None
    for e in sorted(codex, key=lambda e: e["mtime"]):
        limit = e["state"].get("limit") or limit
    codex_extra = {
        "id": "codex",
        "found": any(d.is_dir() for d in CODEX_DIRS),
        "lastDay": latest_day(codex_entries),
    }
    if limit and limit[2] > time.time():
        codex_extra["limit"] = {
            "usedPercent": limit[0],
            "windowMinutes": limit[1],
            "resetsAt": limit[2] * 1000,
        }

    tools = [
        summarize(
            "Claude Code",
            claude_entries,
            window_days,
            since,
            {
                "id": "claude",
                "found": any(d.is_dir() for d in CLAUDE_DIRS),
                "lastDay": latest_day(claude_entries),
            },
        ),
        summarize("Codex", codex_entries, window_days, since, codex_extra),
    ]
    cursor = read_cursor(since)
    if cursor is None:
        tools.append({"id": "cursor", "name": "Cursor", "found": False})
    elif "error" in cursor:
        tools.append(
            {"id": "cursor", "name": "Cursor", "found": True, "error": cursor["error"]}
        )
    else:
        last = (
            datetime.fromtimestamp(cursor["last"]).strftime("%Y-%m-%d")
            if cursor["last"]
            else None
        )
        tools.append(
            summarize(
                "Cursor",
                [(cursor["days"], None)],
                window_days,
                since,
                {"id": "cursor", "found": True, "lastDay": last},
            )
        )

    print(
        json.dumps(
            {
                "days": window,
                "from": window_days[0],
                "to": window_days[-1],
                "tools": tools,
            }
        )
    )


if __name__ == "__main__":
    main()
