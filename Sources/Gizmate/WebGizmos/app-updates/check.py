# /// script
# requires-python = ">=3.12"
# ///
"""Apps on this Mac that have a newer version, as JSON. Only reads.

- Homebrew casks (`brew outdated --cask --greedy`), updated with `brew upgrade --cask`.
- App Store apps (an _MASReceipt in the bundle), against Apple's public lookup API.
- Apps that update themselves with Sparkle (SUFeedURL in Info.plist), against their feed.
"""

import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import urllib.request
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
APP_DIRS = ["/Applications", os.path.expanduser("~/Applications")]


def version_key(v):
    parts = re.findall(r"\d+|[a-zA-Z]+", str(v or ""))
    return [(0, int(p)) if p.isdigit() else (-1, p) for p in parts]


def newer(latest, current):
    return bool(latest) and bool(current) and version_key(latest) > version_key(current)


def fetch(url):
    request = urllib.request.Request(
        url, headers={"User-Agent": "app-updates-check/1.0"}
    )
    with urllib.request.urlopen(request, timeout=12) as r:
        return r.read()


def brew_json(brew, *args):
    env = dict(os.environ, HOMEBREW_NO_AUTO_UPDATE="1", HOMEBREW_NO_ENV_HINTS="1")
    run = subprocess.run(
        [brew, *args, "--json=v2"], capture_output=True, text=True, timeout=60, env=env
    )
    return json.loads(run.stdout or "{}").get("casks", [])


def brew_outdated(brew):
    casks = brew_json(brew, "outdated", "--cask", "--greedy")
    info = {}
    if casks:
        for c in brew_json(brew, "info", "--cask", *[c["name"] for c in casks]):
            apps = [
                a["target"]
                if "target" in a
                else os.path.join("/Applications", a["app"][0])
                for a in c.get("artifacts", [])
                if isinstance(a, dict) and "app" in a
            ]
            info[c["token"]] = {
                "name": (c.get("name") or [c["token"]])[0],
                "path": apps[0] if apps else None,
                "auto": bool(c.get("auto_updates")),
            }
    rows = []
    for c in casks:
        i = info.get(c["name"], {})
        rows.append(
            {
                "source": "homebrew",
                "id": c["name"],
                "name": i.get("name", c["name"]),
                "path": i.get("path"),
                "current": c["installed_versions"][-1].split(",")[0],
                "latest": c["current_version"].split(",")[0],
                # a cask that updates itself is only upgraded with --greedy
                "greedy": i.get("auto", False),
            }
        )
    return rows


def installed_apps():
    for d in APP_DIRS:
        if not os.path.isdir(d):
            continue
        for name in sorted(os.listdir(d)):
            if not name.endswith(".app"):
                continue
            path = os.path.join(d, name)
            try:
                with open(os.path.join(path, "Contents/Info.plist"), "rb") as f:
                    plist = plistlib.load(f)
            except Exception:
                continue
            yield {
                "path": path,
                "name": plist.get("CFBundleDisplayName")
                or plist.get("CFBundleName")
                or name[:-4],
                "bundle": plist.get("CFBundleIdentifier"),
                "short": plist.get("CFBundleShortVersionString"),
                "build": plist.get("CFBundleVersion"),
                "feed": plist.get("SUFeedURL"),
                "mas": os.path.isdir(os.path.join(path, "Contents/_MASReceipt")),
            }


def check_app_store(app):
    data = json.loads(
        fetch(
            "https://itunes.apple.com/lookup?entity=macSoftware&bundleId="
            + app["bundle"]
        )
    )
    results = [
        r for r in data.get("results", []) if r.get("bundleId") == app["bundle"]
    ] or data.get("results", [])
    if not results or not newer(results[0].get("version"), app["short"]):
        return None
    r = results[0]
    return {
        "source": "appstore",
        "id": str(r.get("trackId")),
        "name": app["name"],
        "path": app["path"],
        "current": app["short"],
        "latest": r.get("version"),
    }


def check_sparkle(app):
    best = None  # (build, short version)
    for item in ET.fromstring(fetch(app["feed"])).iter("item"):
        if (item.findtext(SPARKLE + "channel") or "").strip():
            continue  # beta and other opt-in channels
        enc = item.find("enclosure")
        build = (
            item.findtext(SPARKLE + "version")
            or (enc is not None and enc.get(SPARKLE + "version"))
            or None
        )
        short = (
            item.findtext(SPARKLE + "shortVersionString")
            or (enc is not None and enc.get(SPARKLE + "shortVersionString"))
            or build
        )
        if build and (best is None or version_key(build) > version_key(best[0])):
            best = (build, short)
    if not best or not newer(best[0], app["build"] or app["short"]):
        return None
    return {
        "source": "sparkle",
        "id": app["bundle"],
        "name": app["name"],
        "path": app["path"],
        "current": app["short"] or app["build"],
        "latest": best[1] or best[0],
    }


def main():
    rows, problems = [], []
    if brew := shutil.which("brew"):
        try:
            rows += brew_outdated(brew)
        except Exception as e:
            problems.append(f"Homebrew: {e}")
    taken = {r["path"] for r in rows if r.get("path")}
    jobs = []
    for app in installed_apps():
        if app["path"] in taken or not app["bundle"]:
            continue
        if app["mas"]:
            jobs.append((app, check_app_store))
        elif app["feed"] and app["feed"].startswith("https://"):
            jobs.append((app, check_sparkle))

    def run(job):
        app, check = job
        try:
            return check(app), None
        except Exception as e:
            return None, f"{app['name']}: {type(e).__name__}"

    with ThreadPoolExecutor(max_workers=8) as pool:
        for row, problem in pool.map(run, jobs):
            if row:
                rows.append(row)
            if problem:
                problems.append(problem)
    rows.sort(key=lambda r: r["name"].lower())
    json.dump({"updates": rows, "problems": problems}, sys.stdout)


if __name__ == "__main__":
    main()
