"""Pictures of shipped gizmos with sample data, for the site and the README.

Each gizmo's real index.html runs with the real bridge and kit CSS, but its calls
are answered from stubs.js and its files come from a made-up home, /Users/alex.
Nothing of this Mac's data reaches a picture. Output is the transparent page, to
be shown on glass over a gradient (RULES.md › Look).

The bridge comes from the app. Before running, dump it with a TEMPORARY test
(never commit it) that writes, for each id,
    WebGizmoAssets.bridgeScript(gizmo: WebGizmo.load(id:folder:), mode: .live, storage: [:], option: nil)
to /tmp/gizmate-render/bridge/<id>.js, then:
    swiftc -O macimage.swift -o /tmp/gizmate-render/macimage
    python3 render.py <id> [<id> ...] --out ../../assets/gizmos
"""
import sys, os, json, re, shutil, threading, subprocess, hashlib, urllib.parse, http.server, socketserver
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "../../.."))
WORK = "/tmp/gizmate-render"
PORT = 8766
BASE = f"http://localhost:{PORT}"
SAMPLE = f"{WORK}/sample"          # /Users/alex lives here
ACCENT = "#0A84FF"                 # macOS's default accent, what a new person sees


def make_samples():
    from PIL import Image, ImageDraw
    home = f"{SAMPLE}/Users/alex"
    def art(path, size, colors, shapes=6, seed=0):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        im = Image.new("RGB", size, colors[0]); d = ImageDraw.Draw(im); w, h = size
        for i in range(shapes):
            c = colors[(i + 1) % len(colors)]; r = (w + h) // (4 + i % 3)
            x = (seed * 97 + i * 211) % w; y = (seed * 53 + i * 157) % h
            d.ellipse([x - r, y - r, x + r, y + r], fill=c)
        im.save(path)
    art(f"{home}/Music/artwork.jpg", (600, 600), ["#1d3557", "#e63946", "#f1faee", "#a8dadc", "#457b9d"], 7, 3)
    art(f"{home}/Downloads/Moodboard.png", (1200, 800), ["#264653", "#2a9d8f", "#e9c46a", "#f4a261", "#e76f51"], 8, 1)
    art(f"{home}/Downloads/Kyoto trip.jpg", (1200, 900), ["#ffb4a2", "#e5989b", "#b5838d", "#6d6875", "#ffcdb2"], 6, 5)
    art(f"{home}/Pictures/Clipboard picture.png", (900, 560), ["#0b132b", "#1c2541", "#3a506b", "#5bc0be", "#6fffe9"], 6, 7)
    for name, size in [("Q3 report.pdf", 2_400_000), ("Invoice 1042.pdf", 184_000), ("brand-assets.zip", 48_200_000),
                       ("Pitch deck.key", 12_700_000), ("Figma-124.dmg", 96_100_000), ("notes.txt", 3_100)]:
        p = f"{home}/Downloads/{name}"; os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f: f.truncate(size)   # sparse: the right size, no content
    # Screenshots: pictures of this project's own public pages and tools, nothing of this screen.
    shots = f"{home}/Desktop/Screenshots"; os.makedirs(shots, exist_ok=True)
    for i, src in enumerate(["system-monitor.png", "explain.png", "color-picker.png", "qr-from-screen.png"]):
        bg = Image.new("RGB", (1440, 900), ["#2f7bff", "#ff8a3d", "#19c6d8", "#ff5e7e"][i])
        tool = Image.open(os.path.join(REPO, "site/assets/gizmos", src)).convert("RGBA")
        plate = Image.new("RGBA", tool.size, (33, 33, 33, 255)); plate.alpha_composite(tool)
        bg.paste(plate.convert("RGB").resize((tool.width * 2, tool.height * 2)), (180, 120))
        bg.save(f"{shots}/Screenshot 2026-12-1{6 - i // 2} at {14 - i}.{12 + i * 7:02d}.{30 + i:02d}.png")


def write_listing():
    """fs.list / fs.stat answers for the made-up home, newest first, dated from now."""
    import time
    now = time.time() * 1000; listing = {}
    for dirpath, dirs, files in os.walk(f"{SAMPLE}/Users/alex"):
        virt = dirpath[len(SAMPLE):]; entries = []
        pics = lambda n: (not n.lower().endswith((".png", ".jpg")), n)
        for i, name in enumerate(sorted(dirs) + sorted(files, key=pics)):
            full = os.path.join(dirpath, name); t = now - (i + 1) * 47 * 60e3
            entries.append({"name": name, "path": f"{virt}/{name}", "isDirectory": os.path.isdir(full),
                            "size": os.path.getsize(full) if os.path.isfile(full) else 0, "modified": t, "created": t, "added": t})
        listing[virt] = entries
    open(f"{WORK}/listing.js", "w").write("window.__LISTING__ = " + json.dumps(listing) + ";")


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=WORK, **k)
    def log_message(self, *a): pass
    def png(self, path):
        self.send_response(200); self.send_header("Content-Type", "image/png"); self.end_headers()
        self.wfile.write(open(path, "rb").read())
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = urllib.parse.parse_qs(u.query)
        if u.path.startswith("/sf/"):
            name = urllib.parse.unquote(u.path[4:]); size = q.get("size", ["13"])[0]; weight = q.get("weight", ["regular"])[0]
            out = f"{WORK}/cache/sf-{hashlib.md5(f'{name}{size}{weight}'.encode()).hexdigest()}.png"
            if not os.path.exists(out):
                os.makedirs(f"{WORK}/cache", exist_ok=True); subprocess.run([f"{WORK}/macimage", "sf", name, size, weight, out], check=True)
            return self.png(out)
        if u.path.startswith("/thumb/") or u.path.startswith("/file/"):
            real = "/" + urllib.parse.unquote(u.path.split("/", 2)[2])
            path = real if real.startswith(("/System/", "/Applications/")) else SAMPLE + "/" + real.lstrip("/")
            if u.path.startswith("/file/") and os.path.exists(path) and not os.path.isdir(path):
                return self.png(path)
            size = q.get("size", ["128"])[0]
            out = f"{WORK}/cache/th-{hashlib.md5(f'{path}{size}'.encode()).hexdigest()}.png"
            if not os.path.exists(out):
                os.makedirs(f"{WORK}/cache", exist_ok=True); subprocess.run([f"{WORK}/macimage", "icon", path, size, out], check=True)
            return self.png(out)
        return super().do_GET()


def build_page(gid):
    src = os.path.join(REPO, "Sources/Gizmate/WebGizmos", gid); dst = f"{WORK}/pages/{gid}"
    shutil.rmtree(dst, ignore_errors=True); shutil.copytree(src, dst)
    bridge = open(f"{WORK}/bridge/{gid}.js").read()
    home = re.search(r'"home":"([^"]*)"', bridge).group(1).replace("\\/", "/")
    accent = re.search(r"--accent: (#[0-9A-Fa-f]{6})", bridge).group(1)
    bridge = (bridge.replace(home.replace("/", "\\/"), "\\/Users\\/alex").replace(home, "/Users/alex")
              .replace(accent, ACCENT).replace("sf://", f"{BASE}/sf/").replace("thumb://", f"{BASE}/thumb")
              .replace("'file://'", f"'{BASE}/file'").replace("const data = {};", "const data = window.__SAMPLE_STORAGE__ || {};"))
    folder = re.search(r'"folder":"([^"]*)"', bridge).group(1)
    bridge = bridge.replace(folder, f"\\/Users\\/alex\\/Gizmos\\/{gid}")
    open(f"{dst}/bridge.js", "w").write(bridge)
    html = open(f"{dst}/index.html").read()
    head = f'<meta charset="utf-8"><script>window.__GIZMO_ID__ = "{gid}";</script><script src="/listing.js"></script><script src="/stubs.js"></script><script src="bridge.js"></script>\n'
    open(f"{dst}/index.html", "w").write(head + html)


SIZES = {"left": (360, 514), "right": (360, 514), "top": (720, 300), "ring": (360, 260)}

def main():
    args = sys.argv[1:]; out = os.path.join(REPO, "site/assets/gizmos")
    if "--out" in args: i = args.index("--out"); out = os.path.abspath(args[i + 1]); args = args[:i] + args[i + 2:]
    os.makedirs(out, exist_ok=True); make_samples(); write_listing()
    shutil.copy(os.path.join(HERE, "stubs.js"), f"{WORK}/stubs.js")
    socketserver.TCPServer.allow_reuse_address = True
    httpd = socketserver.ThreadingTCPServer(("localhost", PORT), Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    with sync_playwright() as p:
        b = p.chromium.launch(executable_path="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        for gid in args:
            build_page(gid)
            g = json.load(open(os.path.join(REPO, "Sources/Gizmate/WebGizmos", gid, "gizmo.json")))
            place = g["place"][0] if isinstance(g["place"], list) else g["place"]
            w, h = g.get("size") or SIZES.get(place, (360, 514))
            pg = b.new_page(viewport={"width": w, "height": h}, device_scale_factor=2)
            pg.on("console", lambda m, gid=gid: m.text.startswith("[stub]") and print(gid, m.text))
            pg.on("pageerror", lambda e, gid=gid: print(gid, "ERROR", e))
            pg.goto(f"{BASE}/pages/{gid}/index.html"); pg.wait_for_timeout(1500)
            pg.evaluate("window.__AFTER__ && window.__AFTER__()"); pg.wait_for_timeout(1200)
            # The size the page asked its window for (ui.fit), unless the stub fixes one.
            size = pg.evaluate("window.__SIZE__ || window.__RESIZE__")
            if size:
                pg.set_viewport_size({"width": int(size["width"]), "height": int(size["height"])}); pg.wait_for_timeout(500)
            pg.screenshot(path=f"{out}/{gid}.png", omit_background=True)
            print("rendered", gid, w, h)
        b.close()
    httpd.shutdown()


if __name__ == "__main__":
    main()
