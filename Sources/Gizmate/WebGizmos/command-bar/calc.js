// Calc.run(query): the result of math or a unit conversion typed into Command Bar, or null. It parses the math
// itself, no eval: 2^10, sqrt(2), 5!, 10 mod 3, 2pi, 15% of 80, 120 + 8%, 5 km to mi, 70 f in c, 2 GB to MiB.
const Calc = (() => {
  const FUNCS = {
    sqrt: Math.sqrt, cbrt: Math.cbrt, abs: Math.abs, exp: Math.exp, ln: Math.log, log: Math.log10, log10: Math.log10, log2: Math.log2,
    sin: Math.sin, cos: Math.cos, tan: Math.tan, asin: Math.asin, acos: Math.acos, atan: Math.atan, sinh: Math.sinh, cosh: Math.cosh, tanh: Math.tanh,
    round: Math.round, floor: Math.floor, ceil: Math.ceil, min: Math.min, max: Math.max, pow: Math.pow, hypot: Math.hypot,
  };
  const CONSTS = { pi: Math.PI, 'π': Math.PI, e: Math.E, tau: 2 * Math.PI, phi: (1 + Math.sqrt(5)) / 2 };

  function tokenize(s) {
    const out = []; let i = 0;
    s = s.replace(/[×✕]/g, '*').replace(/÷/g, '/').replace(/−/g, '-').replace(/\*\*/g, '^');
    while (i < s.length) {
      const c = s[i];
      if (/\s/.test(c)) { i++; continue }
      const num = /^(\d[\d_]*(\.\d*)?|\.\d+)([eE][+-]?\d+)?/.exec(s.slice(i));
      if (num) { out.push({ t: 'n', v: parseFloat(num[0].replace(/_/g, '')) }); i += num[0].length; continue }
      const id = /^[A-Za-zπ][A-Za-z0-9]*/.exec(s.slice(i));
      if (id) { out.push({ t: 'id', v: id[0] }); i += id[0].length; continue }
      if ('+-*/^%(),!'.includes(c)) { out.push({ t: c }); i++; continue }
      throw new Error('bad char');
    }
    return out;
  }

  // expr := term (('+'|'-') term)*, where "a + b%" means a * (1 + b/100)
  function parse(tokens) {
    let p = 0;
    const peek = () => tokens[p], next = () => tokens[p++];
    const expect = (t) => { if (peek()?.t !== t) throw new Error('expected ' + t); p++ };
    function expr() {
      let v = term();
      while (peek()?.t === '+' || peek()?.t === '-') {
        const op = next().t, start = p, r = term(), last = tokens[p - 1];
        const pct = last.t === '%' && last.pct && last.start === start;
        v = pct ? v * (op === '+' ? 1 + r : 1 - r) : op === '+' ? v + r : v - r;
      }
      return v;
    }
    function term() {
      let v = unary();
      for (let k = peek(); k; k = peek()) {
        if (k.t === '*' || k.t === '/') { next(); const r = unary(); v = k.t === '*' ? v * r : v / r }
        else if (k.t === 'id' && k.v.toLowerCase() === 'mod') { next(); const r = unary(); v = ((v % r) + r) % r }
        else if (k.t === 'id' && k.v.toLowerCase() === 'of') { next(); v = v * unary() }
        else if (k.t === 'n' || k.t === '(' || (k.t === 'id' && !/^(mod|of|to|in|as)$/i.test(k.v))) v = v * unary(); // 2pi, 3(4)
        else break;
      }
      return v;
    }
    function unary() {
      if (peek()?.t === '-') { next(); return -unary() }
      if (peek()?.t === '+') { next(); return unary() }
      const b = postfix();
      if (peek()?.t === '^') { next(); return Math.pow(b, unary()) }
      return b;
    }
    function postfix() {
      const start = p;
      let v = atom();
      for (let k = peek(); k?.t === '!' || k?.t === '%'; k = peek()) {
        next();
        if (k.t === '!') v = fact(v);
        else { k.pct = true; k.start = start; v = v / 100 }   // expr() reads the mark for "a + b%"
      }
      return v;
    }
    function atom() {
      const k = next();
      if (k?.t === 'n') return k.v;
      if (k?.t === '(') { const v = expr(); expect(')'); return v }
      if (k?.t === 'id') {
        const name = k.v.toLowerCase(), f = FUNCS[name];
        if (f && peek()?.t === '(') {
          next(); const args = [expr()];
          while (peek()?.t === ',') { next(); args.push(expr()) }
          expect(')'); return f(...args);
        }
        if (f && peek()) return f(unary()); // sqrt 16
        if (name in CONSTS) return CONSTS[name];
      }
      throw new Error('unexpected');
    }
    const v = expr();
    if (p !== tokens.length) throw new Error('trailing');
    return v;
  }
  function fact(n) {
    if (n < 0 || !Number.isInteger(n) || n > 170) return NaN;
    let r = 1; for (let i = 2; i <= n; i++) r *= i; return r;
  }
  function evaluate(s) {
    const tokens = tokenize(s);
    if (!tokens.length) throw new Error('empty');
    return parse(tokens);
  }

  // [factor to the dimension's base unit, names...]; the first name is the one shown.
  const UNITS = {
    length: [[1e-9, 'nm', 'nanometer'], [1e-6, 'µm', 'um', 'micron', 'micrometer'], [1e-3, 'mm', 'millimeter'], [1e-2, 'cm', 'centimeter'],
      [1, 'm', 'meter'], [1000, 'km', 'kilometer'], [0.0254, 'in', 'inch', '"'], [0.3048, 'ft', 'foot', 'feet', "'"], [0.9144, 'yd', 'yard'],
      [1609.344, 'mi', 'mile'], [1852, 'nmi', 'nautical mile']],
    mass: [[1e-6, 'mg', 'milligram'], [1e-3, 'g', 'gram', 'gramme'], [1, 'kg', 'kilogram', 'kilo'], [1000, 't', 'tonne', 'metric ton'],
      [0.028349523125, 'oz', 'ounce'], [0.45359237, 'lb', 'pound'], [6.35029318, 'st', 'stone'], [907.18474, 'short ton', 'ton']],
    volume: [[1e-3, 'ml', 'milliliter'], [1e-2, 'cl', 'centiliter'], [0.1, 'dl', 'deciliter'], [1, 'l', 'liter'], [1000, 'm3', 'm³', 'cubic meter'],
      [3.785411784, 'gal', 'gallon', 'us gallon'], [4.54609, 'imperial gallon', 'uk gallon'], [0.946352946, 'qt', 'quart'], [0.473176473, 'pt', 'pint'],
      [0.2365882365, 'cup'], [0.0295735295625, 'fl oz', 'floz', 'fluid ounce'], [0.01478676478125, 'tbsp', 'tablespoon'], [0.00492892159375, 'tsp', 'teaspoon']],
    area: [[1e-4, 'cm2', 'cm²', 'square centimeter'], [1, 'm2', 'm²', 'sqm', 'square meter'], [1e6, 'km2', 'km²', 'square kilometer'],
      [0.09290304, 'ft2', 'ft²', 'sqft', 'square foot', 'square feet'], [0.00064516, 'in2', 'in²', 'square inch'],
      [2589988.110336, 'mi2', 'mi²', 'square mile'], [4046.8564224, 'acre'], [10000, 'ha', 'hectare']],
    time: [[1e-3, 'ms', 'millisecond'], [1, 's', 'sec', 'second'], [60, 'min', 'minute'], [3600, 'h', 'hr', 'hour'], [86400, 'd', 'day'],
      [604800, 'wk', 'week'], [2629746, 'month'], [31556952, 'yr', 'year']],
    speed: [[1, 'm/s', 'mps'], [1 / 3.6, 'km/h', 'kmh', 'kph'], [0.44704, 'mph', 'mi/h'], [0.514444444, 'kn', 'knot', 'kt'], [0.3048, 'ft/s', 'fps']],
    // The only case-sensitive names: MB is megabytes, Mb megabits.
    data: [[1 / 8, 'bit', 'b'], [1, 'byte', 'B'], ...['K', 'M', 'G', 'T', 'P'].flatMap((p, i) => [
      [1000 ** (i + 1), `${p}B`, `${p}byte`, ['kilo', 'mega', 'giga', 'tera', 'peta'][i] + 'byte'],
      [1024 ** (i + 1), `${p}iB`, `${p}ibibyte`],
      [1000 ** (i + 1) / 8, `${p}bit`, `${p}b`, `${p}bps`]])],
    energy: [[1, 'j', 'joule'], [1000, 'kj', 'kilojoule'], [4.184, 'cal', 'calorie'], [4184, 'kcal', 'kilocalorie'],
      [3.6e6, 'kwh', 'kilowatt hour'], [3600, 'wh', 'watt hour']],
    pressure: [[1, 'pa', 'pascal'], [1000, 'kpa'], [1e5, 'bar'], [100, 'hpa', 'mbar'], [101325, 'atm', 'atmosphere'], [6894.757293168, 'psi']],
    angle: [[1, 'rad', 'radian'], [Math.PI / 180, 'deg', 'degree', '°']],
  };
  const TEMP = {
    c: { to: (v) => v, from: (v) => v, label: '°C' },
    f: { to: (v) => (v - 32) * 5 / 9, from: (v) => v * 9 / 5 + 32, label: '°F' },
    k: { to: (v) => v - 273.15, from: (v) => v + 273.15, label: 'K' },
  };
  const TEMP_NAMES = { c: 'c', '°c': 'c', celsius: 'c', centigrade: 'c', f: 'f', '°f': 'f', fahrenheit: 'f', k: 'k', kelvin: 'k', kelvins: 'k' };
  const exact = new Map(), loose = new Map();
  for (const [dim, list] of Object.entries(UNITS)) for (const [f, ...names] of list) {
    const u = { dim, f, label: names[0] };
    for (const n of names) {
      if (dim === 'data') exact.set(n, u);
      else if (!loose.has(n.toLowerCase())) loose.set(n.toLowerCase(), u);
    }
  }
  function unit(raw) {
    // "sq m" is "square m", metre and litre are meter and liter, and a plural is tried without its s.
    const s = raw.trim().replace(/\s+/g, ' ').replace(/^(square|sq) (\w+)$/i, 'square $2').replace(/(met|lit)re(s?)$/i, '$1er$2');
    const lower = s.toLowerCase(), t = TEMP_NAMES[lower] || TEMP_NAMES[lower.replace(/^degrees? /, '')];
    if (t) return { dim: 'temp', t };
    for (const x of [s, s.replace(/es$/, ''), s.replace(/s$/, '')]) {
      const found = exact.get(x) || loose.get(x.toLowerCase())
        || (x.length > 3 && [...exact].find(([k]) => k.toLowerCase() === x.toLowerCase())?.[1]);
      if (found) return found;
    }
    return null;
  }

  function convert(q) {
    const m = /^(.+?)\s*(?:\bto\b|\bin\b|\binto\b|\bas\b|->|→|=)\s*([^\d].*)$/i.exec(q.trim());
    const to = m && unit(m[2]);
    if (!to) return null;
    // The left side is an amount followed by a unit: try each split, longest unit first.
    const left = m[1].trim();
    for (let cut = Math.max(0, left.length - 24); cut < left.length; cut++) {
      const head = left.slice(0, cut), tail = left.slice(cut);
      if (cut > 0 && /[A-Za-z]/.test(head.slice(-1)) && /^[A-Za-z]/.test(tail)) continue; // not inside a word
      const from = unit(tail);
      if (!from || from.dim !== to.dim) continue;
      let v;
      try { v = head.trim() ? evaluate(head) : 1 } catch { continue }
      if (!isFinite(v)) continue;
      const temp = to.dim === 'temp';
      const r = temp ? TEMP[to.t].from(TEMP[from.t].to(v)) : v * from.f / to.f;
      const label = temp ? TEMP[to.t].label : to.label, fromLabel = temp ? TEMP[from.t].label : from.label;
      return { value: r, unit: label, text: `${fmt(v)} ${fromLabel} = ${fmt(r)} ${label}` };
    }
    return null;
  }

  function fmt(n) {
    if (!isFinite(n)) return String(n);
    if (n !== 0 && (Math.abs(n) >= 1e15 || Math.abs(n) < 1e-6)) return n.toPrecision(10).replace(/\.?0+e/, 'e');
    return n.toLocaleString('en-US', { maximumSignificantDigits: 12 });
  }
  const plain = (n) => String(+n.toPrecision(15));

  // A query is math when it parses and is more than a bare number.
  function run(q) {
    q = q.trim();
    if (!q) return null;
    const c = convert(q);
    if (c) return { kind: 'convert', display: `${fmt(c.value)} ${c.unit}`, copy: plain(c.value), detail: c.text };
    if (!/[\d(π]/.test(q) && !/^(pi|e|tau|phi)$/i.test(q)) return null;
    if (/^[\d.,_\s]+$/.test(q)) return null;
    try {
      const v = evaluate(q);
      return typeof v === 'number' && !Number.isNaN(v) ? { kind: 'math', display: fmt(v), copy: plain(v), detail: q } : null;
    } catch { return null }
  }
  return { run };
})();
