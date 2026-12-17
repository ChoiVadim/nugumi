// Sample answers for the bridge, per gizmo (render.py). Shapes follow ~/Gizmos/README.md.
// Everything here is invented for a made-up person, Alex: no data from a real Mac.
(() => {
  const H = "/Users/alex";
  const jitter = (v, k = 0.15) => v * (1 - k + Math.random() * 2 * k);
  const now = Date.now(), min = 60e3, hour = 60 * min;
  const SYS = (n) => `/System/Applications/${n}.app`;
  const STUBS = {
    "now-playing": {
      calls: {
        "media.nowPlaying": { app: "Music", title: "Weightless", artist: "Marconi Union", album: "Weightless (Ambient Transmission Vol. 2)",
          duration: 485, position: 172, playing: true, artwork: `${H}/Music/artwork.jpg` },
      },
    },
    sound: {
      calls: {
        "audio.devices": [
          { uid: "spk", name: "MacBook Air Speakers", transport: "built-in", input: false, output: true, defaultOutput: true, systemOutput: true, volume: 0.62, muted: false },
          { uid: "pods", name: "AirPods Pro", transport: "bluetooth", input: true, output: true, volume: 0.5, inputVolume: 0.7 },
          { uid: "mic", name: "MacBook Air Microphone", transport: "built-in", input: true, output: false, defaultInput: true, inputVolume: 0.74, inputMuted: false },
        ],
        "audio.apps": [
          { pid: 501, name: "Music", bundleID: "com.apple.Music", path: SYS("Music"), playing: true, volume: 1, output: null },
          { pid: 502, name: "Safari", bundleID: "com.apple.Safari", path: "/Applications/Safari.app", playing: false, volume: 0.8, output: null },
          { pid: 503, name: "FaceTime", bundleID: "com.apple.FaceTime", path: SYS("FaceTime"), playing: false, volume: 1, output: "pods" },
          { pid: 504, name: "Podcasts", bundleID: "com.apple.podcasts", path: SYS("Podcasts"), playing: false, volume: 1.2, output: null },
        ],
        "audio.volume": { volume: 0.62, muted: false },
      },
    },
    "task-manager": {
      size: [480, 560],
      calls: {
        "apps.running": [
          { name: "Safari", bundleID: "com.apple.Safari", pid: 610, path: "/Applications/Safari.app", active: true },
          { name: "Xcode", bundleID: "com.apple.dt.Xcode", pid: 611, path: "/Applications/Xcode.app" },
          { name: "Music", bundleID: "com.apple.Music", pid: 612, path: SYS("Music") },
          { name: "Photos", bundleID: "com.apple.Photos", pid: 613, path: SYS("Photos") },
          { name: "Mail", bundleID: "com.apple.mail", pid: 614, path: SYS("Mail") },
          { name: "Notes", bundleID: "com.apple.Notes", pid: 615, path: SYS("Notes") },
          { name: "Finder", bundleID: "com.apple.finder", pid: 616, path: "/System/Library/CoreServices/Finder.app" },
        ],
        "system.processes": () => [
          ["Safari", 610, "/Applications/Safari.app/Contents/MacOS/Safari", 18, 820e6, 9],
          ["Safari Web Content", 640, "/Applications/Safari.app/Contents/XPCServices/WebContent", 24, 610e6, 12],
          ["Xcode", 611, "/Applications/Xcode.app/Contents/MacOS/Xcode", 31, 1.9e9, 15],
          ["Music", 612, SYS("Music") + "/Contents/MacOS/Music", 4, 240e6, 2],
          ["Photos", 613, SYS("Photos") + "/Contents/MacOS/Photos", 7, 410e6, 4],
          ["Mail", 614, SYS("Mail") + "/Contents/MacOS/Mail", 2, 190e6, 1],
          ["Notes", 615, SYS("Notes") + "/Contents/MacOS/Notes", 1, 120e6, 0.5],
          ["Finder", 616, "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", 1, 150e6, 0.6],
          ["WindowServer", 150, "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", 12, 380e6, 6],
          ["kernel_task", 0, "kernel_task", 9, 60e6, 3],
          ["mds_stores", 320, "/System/Library/Frameworks/CoreServices.framework/mds_stores", 3, 90e6, 1],
        ].map(([name, pid, command, cpu, memory, energy]) => ({ pid, ppid: 1, name, command, tty: "??", cpu: jitter(cpu), memory,
          energy: jitter(energy), diskRead: jitter(2e5), diskWrite: jitter(1e5), netIn: jitter(3e4), netOut: jitter(1e4) })),
        "system.usage": () => ({ cpu: jitter(0.23), cores: 8, memory: { total: 16e9, used: 11.2e9, app: 7.4e9, wired: 2.1e9,
          compressed: 1.7e9, cached: 3.1e9, swap: 0.4e9, pressure: "normal" } }),
      },
    },
    "folder-hub": {
      storage: { folders: JSON.stringify([`${H}/Downloads`, `${H}/Desktop/Screenshots`, `${H}/Pictures`]), root: `${H}/Downloads` },
    },
    screenshots: {
      calls: {
        exec: (a) => a.command.startsWith("defaults read") ? { code: 0, stdout: `${H}/Desktop/Screenshots\n`, stderr: "" }
          : a.command.includes("kMDItemIsScreenCapture") ? { code: 0, stdout: (a.args || []).join("\n"), stderr: "" } : { code: 0, stdout: "", stderr: "" },
      },
    },
    displays: {
      calls: {
        "display.list": [
          { id: 1, screen: 1, name: "Built-in Retina Display", builtin: true, main: true, brightness: 0.82, dim: 1, ddc: false },
          { id: 2, screen: 2, name: "Studio Display", builtin: false, main: false, brightness: 0.64, volume: 0.4, dim: 1, ddc: true },
        ],
      },
    },
    clipboard: {
      storage: { items: JSON.stringify([
        { id: "c1", kind: "text", text: "https://developer.apple.com/design/human-interface-guidelines/materials", hash: "t1", time: "2:41 PM", pinned: true },
        { id: "c2", kind: "image", path: `${H}/Pictures/Clipboard picture.png`, hash: "i1", time: "2:38 PM" },
        { id: "c3", kind: "text", text: "Meet at the Seongsu café at 3. I'll bring the prints.", hash: "t2", time: "2:30 PM" },
        { id: "c4", kind: "file", path: `${H}/Downloads/Q3 report.pdf`, hash: "f1", time: "2:12 PM" },
        { id: "c5", kind: "text", text: "Studio 4B, 12 Seongsu-ro, Seoul", hash: "t3", time: "1:58 PM" },
        { id: "c6", kind: "text", text: "const words = text.split(/\\s+/).filter(Boolean).length;", hash: "t4", time: "1:40 PM" },
      ]) },
    },
  };
  const L = window.__LISTING__ || {};
  const entry = (path) => { const dir = path.replace(/\/[^/]*$/, ""); return (L[dir] || []).find((e) => e.path === path) || (L[path] ? { name: path.split("/").pop(), path, isDirectory: true, size: 0, modified: now, created: now, added: now } : null); };
  const DEFAULTS = { "fs.list": (a) => L[a.path] || [], "fs.stat": (a) => entry(a.path), resize: (a) => ((window.__RESIZE__ = a), true), subscribe: true, unsubscribe: true, "ui.fit": true, toast: true, watch: true, unwatch: true, log: true };
  const S = STUBS[window.__GIZMO_ID__] || {};
  window.__SAMPLE_STORAGE__ = S.storage || {};
  window.__AFTER__ = S.after;
  window.__SIZE__ = S.size && { width: S.size[0], height: S.size[1] };
  const answer = ({ m, a }) => {
    const v = m in (S.calls || {}) ? S.calls[m] : DEFAULTS[m];
    if (v === undefined) { console.log("[stub] missing", m, JSON.stringify(a ?? {}).slice(0, 160)); return null; }
    return typeof v === "function" ? v(a) : JSON.parse(JSON.stringify(v));
  };
  window.webkit = { messageHandlers: {
    gizmate: { postMessage: (msg) => Promise.resolve(answer(msg)) },
    gizmateLog: { postMessage: (x) => x && x.level === "error" && console.log("[stub] page error", x.text) },
    gizmateStore: { postMessage() {} },
  } };
})();
