// Shared by every page: entrances, the menu-bar clock, the newest download, the star count, Home's form.
document.body.classList.remove("no-js");
const $ = (s, r = document) => r.querySelector(s),
  $$ = (s, r = document) => [...r.querySelectorAll(s)];
const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
const REPO = "ChoiVadim/nugumi";

const rise = new IntersectionObserver(
  (es) => es.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); rise.unobserve(e.target); } }),
  { rootMargin: "0px 0px -8% 0px" },
);
$$("[data-rise]").forEach((el) => rise.observe(el));

// A clock in the menu bar, so the Mac on the page is today's.
function tick() {
  const d = new Date();
  const t = d.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" }) + " " +
    d.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
  $$("[data-clock]").forEach((c) => (c.textContent = t));
}
tick();
setInterval(tick, 20000);

// Always the newest build: read the same feed the app updates from.
fetch(`https://raw.githubusercontent.com/${REPO}/main/appcast-gizmate.xml`)
  .then((r) => r.text())
  .then((xml) => {
    const items = new DOMParser().parseFromString(xml, "text/xml").getElementsByTagName("item"), last = items[items.length - 1];
    const url = last?.getElementsByTagName("enclosure")[0]?.getAttribute("url");
    const ver = last?.getElementsByTagNameNS("*", "shortVersionString")[0]?.textContent;
    if (url && /^https:\/\/github\.com\//.test(url)) $$("[data-dl]").forEach((a) => (a.href = url));
    if (ver) $$("[data-ver]").forEach((v) => (v.textContent = ver));
  })
  .catch(() => {});

// The star count, once there are enough stars to be worth showing.
fetch(`https://api.github.com/repos/${REPO}`)
  .then((r) => r.json())
  .then(({ stargazers_count: n }) => {
    if (!(n >= 25)) return;
    const s = n >= 1000 ? (n / 1000).toFixed(n >= 10000 ? 0 : 1) + "k" : String(n);
    $$("[data-stars]").forEach((el) => (el.textContent = s));
  })
  .catch(() => {});

// Home's agent switch, and the closing button that also copies the request.
$$(".seg button").forEach((b) =>
  b.addEventListener("click", () => $$(".seg button").forEach((x) => x.setAttribute("aria-pressed", String(x === b)))),
);
$("[data-copy]")?.addEventListener("click", () => {
  const text = $("#ask").value.trim();
  if (!text) return;
  navigator.clipboard?.writeText(text)
    .then(() => ($("[data-after]").textContent = "Copied. Paste it into Home once Gizmate is open."))
    .catch(() => {});
});
