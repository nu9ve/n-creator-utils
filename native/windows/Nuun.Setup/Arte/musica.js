// La música y los efectos del Setup de nüün, escritos y sintetizados aquí: sin muestras ni melodías ajenas.
//   bun native/windows/Nuun.Setup/Arte/musica.js [moderno|cartel]
// Deja calma.m4a, lleno.m4a y efectos.m4a en Assets/<estilo> (necesita ffmpeg). Un compás de entrada y dieciséis que se
// repiten; las dos tomas son la misma música. Los pulsos por minuto tienen que ser los de NuunSetup.cs.
import { spawnSync } from "node:child_process";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

const SR = 44100, TAU = Math.PI * 2, SLOT = 3.2, LEAD = 0.07;
const NAMES = ["hover0", "hover1", "hover2", "select", "shift", "start", ...Array.from({ length: 10 }, (_, i) => "tick" + i), "done", "back", "open"];
let seed = 9;
const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647, noise = () => rnd() * 2 - 1;
const hz = (n) => 440 * 2 ** ((n - 69) / 12);

/** Una cinta estéreo. Con `ring`, lo que pasa del final vuelve al principio: el ciclo cierra con sus colas. */
class Tape {
  constructor(seconds, ring = false) { this.n = Math.round(seconds * SR); this.l = new Float32Array(this.n); this.r = new Float32Array(this.n); this.ring = ring; }
  put(at, sound, gain = 1, pan = 0) {
    const a = Math.round(at * SR), left = gain * Math.cos((pan + 1) * Math.PI / 4), right = gain * Math.sin((pan + 1) * Math.PI / 4);
    for (let i = 0; i < sound.length; i++) {
      let k = a + i;
      if (this.ring) k = ((k % this.n) + this.n) % this.n; else if (k < 0 || k >= this.n) continue;
      this.l[k] += sound[i] * left; this.r[k] += sound[i] * right;
    }
  }
  add(other, gain = 1) { for (let i = 0; i < this.n; i++) { this.l[i] += other.l[i] * gain; this.r[i] += other.r[i] * gain; } return this; }
}
const make = (seconds, f) => { const n = Math.round(seconds * SR), b = new Float32Array(n); for (let i = 0; i < n; i++) b[i] = f(i / SR, i); const e = Math.min(n, 220); for (let i = 0; i < e; i++) b[n - 1 - i] *= i / e; return b; };
/** Un filtro de estado variable: graves, banda y agudos. */
const svf = () => { let lo = 0, ba = 0; return (x, f, q = 0.7) => { const g = 2 * Math.sin(Math.PI * Math.min(f, 9000) / SR / 2); let hi = 0; for (let k = 0; k < 2; k++) { hi = x - lo - ba / q; ba += g * hi; lo += g * ba; } return { lo, ba, hi }; }; };

// ── El tablero ────────────────────────────────────────────────────────────
/** Una paleta que cae: el golpe seco del plástico y la madera del mueble. */
function clack(tone = 1, wood = 1) {
  const f = svf(), g = svf(), a = 1900 * tone * (0.9 + rnd() * 0.2), b = 340 * wood * (0.92 + rnd() * 0.16);
  return make(0.09, (t) => { const n = noise(); return f(n, a, 3).ba * Math.exp(-t * 170) * 1.2 + g(n, 5200, 1).ba * Math.exp(-t * 380) * 1.1 + Math.sin(TAU * b * t) * Math.exp(-t * 75) * 0.45; });
}
/** Muchas paletas a la vez, que se van juntando o separando. */
function flutter(tape, at, seconds, count, gain, { from = 0.8, to = 0.8, tone = 1, curve = 1 } = {}) {
  for (let i = 0; i < count; i++) { const x = (i + rnd() * 0.7) / count; tape.put(at + seconds * x ** curve, clack(tone * (0.8 + rnd() * 0.5), 0.8 + rnd() * 0.7), gain * (from + (to - from) * x) * (0.5 + rnd() * 0.5), noise() * 0.75); }
}

// ── Los instrumentos ──────────────────────────────────────────────────────
const epiano = (n, len, bright = 1) => { const f = hz(n); return make(len + 0.5, (t) => { const e = Math.min(1, t * 300) * Math.exp(-t * 1.7) * (t > len ? Math.exp(-(t - len) * 12) : 1); return Math.sin(TAU * f * t + Math.sin(TAU * f * t) * 1.5 * bright * Math.exp(-t * 4) + Math.sin(TAU * f * 14 * t) * 0.13 * bright * Math.exp(-t * 18)) * e; }); };
const vibes = (n, len) => { const f = hz(n); return make(len + 1.4, (t) => { const trem = 1 - 0.22 * (0.5 + 0.5 * Math.sin(TAU * 5.1 * t)); return (Math.sin(TAU * f * t) * Math.exp(-t * 1.6) + Math.sin(TAU * f * 3.98 * t) * 0.22 * Math.exp(-t * 7) + Math.sin(TAU * f * 9.9 * t) * 0.07 * Math.exp(-t * 26)) * trem * Math.min(1, t * 700) * (t > len ? Math.exp(-(t - len) * 5) : 1); }); };
const pad = (n, len) => { const f = hz(n), s = svf(), p = [0, 1, 2].map(() => rnd()); return make(len + 1.2, (t) => { let x = 0; for (let k = 0; k < 3; k++) x += 2 * ((f * (1 + (k - 1) * 0.0042) * t + p[k]) % 1) - 1; return s(x / 3, 520 + 260 * Math.sin(t * 0.9), 0.8).lo * Math.min(1, t / 0.6) * (t > len ? Math.max(0, 1 - (t - len) / 1.2) : 1); }); };
const pluck = (n, len, open = 1) => { const f = hz(n), s = svf(); return make(len, (t) => s((2 * ((f * t) % 1) - 1) * 0.6 + (((f * 1.004 * t) % 1) > 0.5 ? 0.4 : -0.4), 300 + 2600 * open * Math.exp(-t * 11), 1.8).lo * Math.exp(-t * 6) * Math.min(1, t * 900)); };
const sub = (n, len) => { while (n < 31) n += 12; const f = hz(n), s = svf(); return make(len, (t) => s(Math.sin(TAU * f * t) + 0.4 * (2 * ((f * t) % 1) - 1), 420, 0.8).lo * Math.min(1, t * 260) * Math.exp(-t * 1.6) * Math.min(1, (len - t) * 40)); };
/** Contrabajo pulsado (Karplus-Strong), con su dedo. */
const upright = (n, len) => { const f = hz(n), size = Math.round(SR / f), line = new Float32Array(size), s = svf(), o = svf(); for (let i = 0; i < size; i++) line[i] = s(noise(), 900, 0.7).lo * 2.4; let k = 0, last = 0; return make(len + 0.25, (t) => { const x = line[k]; last = last * 0.42 + x * 0.58; line[k] = last * 0.9965; k = (k + 1) % size; return o(x, 1300, 0.7).lo * (t > len ? Math.exp(-(t - len) * 22) : 1) + Math.sin(TAU * f * t) * 0.35 * Math.exp(-t * 3) * (t > len ? Math.exp(-(t - len) * 22) : 1); }); };
const kick = () => make(0.3, (t) => Math.sin(TAU * (48 * t + 3.4 * (1 - Math.exp(-t * 32)))) * Math.exp(-t * 11) + noise() * Math.exp(-t * 500) * 0.15);
const hat = (len = 0.05) => { const s = svf(); return make(len + 0.03, (t) => s(noise(), 8800, 0.8).hi * Math.exp(-t / len * 2.4)); };
const snap = () => { const s = svf(); return make(0.16, (t) => s(noise(), 1700, 1.3).ba * Math.exp(-t * 28) + Math.sin(TAU * 190 * t) * Math.exp(-t * 34) * 0.4); };
const brush = (len, up = 0.4) => { const s = svf(); return make(len, (t) => s(noise(), 3400, 0.8).ba * (t / len < up ? t / len / up : (1 - t / len) / (1 - up)) ** 1.4); };
const ride = () => { const s = svf(), f = [3170, 4210, 5330, 6790]; return make(0.7, (t) => (f.reduce((x, y) => x + Math.sin(TAU * y * t), 0) * 0.12 + s(noise(), 7600, 1).hi * 0.35) * Math.exp(-t * 8)); };
/** El aire del tren sobre la vía. */
const rush = (len) => { const s = svf(); return make(len, (t) => s(noise(), 300 + 900 * Math.min(1, t / len), 0.7).lo * Math.min(1, t / len * 1.6) * Math.min(1, (len - t) * 3)); };

/** Una sala pequeña: cuatro peines y dos pasatodo por lado. En una cinta en anillo da dos vueltas, y su cola también cierra. */
function room(tape, wet, long = 0.76) {
  for (const [side, off] of [[tape.l, 0], [tape.r, 23]]) {
    const combs = [1557, 1617, 1491, 1422].map((d) => ({ b: new Float32Array(d + off), k: 0, s: 0 })), alls = [556, 225].map((d) => ({ b: new Float32Array(d + off), k: 0 })), out = new Float32Array(tape.n);
    for (let lap = tape.ring ? 0 : 1; lap < 2; lap++) for (let i = 0; i < tape.n; i++) {
      let y = 0;
      for (const c of combs) { const v = c.b[c.k]; c.s = v * 0.7 + c.s * 0.3; c.b[c.k] = side[i] + c.s * long; c.k = (c.k + 1) % c.b.length; y += v; }
      for (const a of alls) { const v = a.b[a.k], z = v - y * 0.5; a.b[a.k] = y + v * 0.5; a.k = (a.k + 1) % a.b.length; y = z; }
      out[i] = y;
    }
    for (let i = 0; i < tape.n; i++) side[i] += out[i] * wet;
  }
  return tape;
}

// ── Moderno: noche, piano eléctrico y pulso de tren ───────────────────────
const moderno = {
  bpm: 112, chime: [57, 64, 67, 72], ladder: [57, 60, 62, 64, 67, 69, 72, 74, 76, 79],
  song(b) {
    const calm = new Tape(b * 64, true), full = new Tape(b * 64, true), dry = new Tape(b * 64, true), dryFull = new Tape(b * 64, true);
    const chords = [[45, 60, 64, 67, 71], [41, 60, 64, 67, 69], [38, 60, 65, 69, 72], [40, 59, 62, 67, 71], [45, 60, 64, 67, 71], [48, 59, 64, 67, 74], [41, 60, 64, 69, 72], [43, 60, 62, 67, 71]];
    chords.forEach(([root, ...notes], c) => {
      const at = c * 8 * b;
      notes.forEach((n, i) => { const p = pad(n - 12, b * 7.6), q = (i - 1.5) * 0.4; calm.put(at, p, 0.17, q); full.put(at, p, 0.13, -q); });
      for (const [when, len, gain] of [[0, 1.4, 1], [2.5, 0.8, 0.6], [5.5, 1.6, 0.8]]) notes.forEach((n, i) => { const e = epiano(n, b * len, 0.8); calm.put(at + when * b + i * 0.009, e, 0.12 * gain, (i - 1.5) * 0.3); full.put(at + when * b + i * 0.009, e, 0.1 * gain, (i - 1.5) * 0.3); });
      calm.put(at, sub(root - 12, b * 3.6), 0.27); calm.put(at + 5 * b, sub(root - 12, b * 2.4), 0.2);
      for (let s = 0; s < 16; s++) { const n = s % 8 === 7 ? root : s % 8 === 3 ? root - 5 : root - 12; dryFull.put(at + s * b / 2, sub(n, b * 0.42), s % 2 ? 0.2 : 0.27); }
      const run = [0, 2, 1, 3, 2, 0, 3, 1];
      for (let s = 0; s < 32; s++) if (s % 4 !== 0 || c % 2) full.put(at + s * b / 4, pluck(notes[run[s % 8]] + (s % 16 > 11 ? 12 : 0), b * 0.5, 0.4 + 0.6 * (s / 32)), 0.085, Math.sin(s * 0.9) * 0.6);
    });
    // La melodía entra a la mitad: larga, sobre los renglones que giran.
    [[32, 76, 3], [35, 74, 1], [36, 72, 3.5], [40, 71, 2], [42, 74, 2], [44, 79, 3.5], [48, 76, 3], [51, 77, 1], [52, 72, 3.5], [56, 74, 2], [58, 71, 2], [60, 67, 3.5]].forEach(([w, n, len]) => { full.put(w * b, vibes(n, len * b), 0.15, 0.2); full.put((w + 0.75) * b, vibes(n, len * b * 0.7), 0.045, -0.5); calm.put(w * b, epiano(n, len * b, 0.4), 0.06, 0.2); });
    for (let k = 0; k < 64; k++) {
      dryFull.put(k * b, kick(), 0.36); dryFull.put((k + 0.5) * b, hat(0.06), 0.12, 0.25); if (k % 2) dryFull.put(k * b, snap(), 0.2, -0.05);
      // Las ruedas en la junta de la vía: ta-tac, y otra vez.
      for (const [w, g, x] of [[0, 1, -0.35], [0.25, 0.62, 0.3], [0.75, 0.38, 0.5]]) { dryFull.put((k + w) * b, clack(1 + x * 0.3, 1.1), 0.52 * g, x); if (k % 2 === 0 && w < 0.5) dry.put((k + w) * b, clack(0.9, 1), 0.3 * g, x); }
    }
    for (const w of [15, 31, 47, 63]) { flutter(dryFull, w * b, b * 0.95, 14, 0.34, { from: 0.4, to: 1 }); flutter(dry, (w + 0.2) * b, b * 0.7, 6, 0.2); }
    room(calm, 0.045); room(full, 0.035);
    return [calm.add(dry), full.add(dryFull)];
  },
  intro(b) { const t = new Tape(b * 4); flutter(t, 0, b * 3.4, 34, 0.36, { from: 1, to: 0.25, curve: 1.5 }); [57, 64, 67, 71].forEach((n, i) => t.put((1 + i * 0.5) * b, epiano(n, b * 1.5), 0.12, i * 0.2 - 0.3)); return room(t, 0.04); },
  tone: (n, len) => epiano(n, len, 0.9),
};

// ── Cartel: trío de café, contrabajo, escobillas y vibráfono ──────────────
const cartel = {
  bpm: 126, chime: [53, 60, 64, 69], ladder: [60, 62, 65, 67, 69, 72, 74, 77, 79, 81],
  song(b) {
    const calm = new Tape(b * 64, true), full = new Tape(b * 64, true), dry = new Tape(b * 64, true), dryFull = new Tape(b * 64, true), swing = 0.64;
    // raíz, tipo: mayor con séptima, menor o dominante
    const bars = [[41, "M"], [38, "m"], [43, "m"], [36, "d"], [45, "m"], [38, "d"], [43, "m"], [36, "d"], [46, "M"], [45, "m"], [43, "m"], [41, "M"], [40, "h"], [45, "d"], [43, "m"], [36, "d"]];
    const kind = { M: [4, 7, 11, 14], m: [3, 7, 10, 14], d: [4, 10, 14, 21], h: [3, 6, 10, 15] };
    bars.forEach(([root, k], c) => {
      const at = c * 4 * b, next = bars[(c + 1) % 16][0], third = kind[k][0], fifth = k === "h" ? 6 : 7;
      const notes = kind[k].map((x) => { let n = root + x; while (n < 57) n += 12; while (n > 72) n -= 12; return n; });
      const lead = next + (next > root ? -1 : 1);
      [root, root + third, root + fifth, lead].forEach((n, i) => { while (n > 48) n -= 12; dryFull.put(at + i * b, upright(n, b * 0.92), i ? 0.42 : 0.5, -0.05); });
      dry.put(at, upright(root, b * 1.8), 0.5); dry.put(at + 2 * b, upright(root + fifth > 48 ? root - 12 + fifth : root + fifth, b * 1.6), 0.4);
      const comp = c % 2 ? [[1 + swing, 0.5], [3, 0.8]] : [[0, 1.2], [2 + swing, 0.5]];
      for (const [w, len] of comp) notes.forEach((n, i) => { full.put(at + w * b, epiano(n, len * b, 0.35), 0.07, (i - 1.5) * 0.25 - 0.2); });
      notes.forEach((n, i) => calm.put(at + i * b * (c % 2 ? 1 : 0.5), vibes(n, b * 3), 0.1, (i - 1.5) * 0.3));
    });
    [[0, 72, 1], [1 + swing, 69, 0.4], [2, 72, 1], [3, 76, 1.5], [5 + swing, 74, 0.4], [6, 72, 0.7], [6 + swing, 69, 1.5], [9, 70, 0.6], [9 + swing, 74, 0.4], [10, 77, 1.5], [12, 76, 0.6], [12 + swing, 74, 0.4], [13, 70, 0.6], [13 + swing, 67, 2],
      [17, 72, 0.6], [17 + swing, 76, 0.4], [18, 79, 1.5], [20 + swing, 78, 0.4], [21, 76, 0.6], [21 + swing, 74, 0.4], [22, 72, 1.5], [24 + swing, 70, 0.4], [25, 74, 1], [26, 77, 1], [27 + swing, 76, 0.4], [28, 74, 0.6], [28 + swing, 70, 0.4], [29, 67, 2.5],
      [32, 77, 1.5], [33 + swing, 74, 0.4], [34, 70, 1.5], [36, 76, 1.5], [37 + swing, 72, 0.4], [38, 69, 1.5], [40, 74, 1.5], [41 + swing, 70, 0.4], [42, 67, 1], [43, 70, 1], [44, 69, 3], [48, 70, 0.6], [48 + swing, 74, 0.4], [49, 76, 1], [50, 79, 1.5],
      [52, 77, 0.6], [52 + swing, 76, 0.4], [53, 73, 1], [54, 69, 1.5], [56, 70, 0.6], [56 + swing, 74, 0.4], [57, 77, 0.6], [57 + swing, 74, 0.4], [58, 70, 1.5], [60, 72, 0.6], [60 + swing, 70, 0.4], [61, 67, 0.6], [61 + swing, 64, 2]].forEach(([w, n, len]) => full.put(w * b, vibes(n, len * b), 0.17, 0.22));
    for (let k = 0; k < 64; k++) {
      dryFull.put(k * b, ride(), 0.055, 0.35); if (k % 2) dryFull.put((k + swing) * b, ride(), 0.036, 0.35);
      dryFull.put(k * b, brush(b * 0.9, k % 2 ? 0.12 : 0.5), k % 2 ? 0.13 : 0.06, -0.25); dry.put(k * b, brush(b * 0.95, 0.5), 0.032, k % 2 ? 0.3 : -0.3);
      if (k % 4 === 0) dryFull.put(k * b, kick(), 0.2);
      // El tren va en el tablero: dos golpes juntos y uno que contesta.
      for (const [w, g, x] of [[0, 0.9, -0.4], [swing / 2, 0.45, 0.1], [swing, 0.7, 0.4]]) { dryFull.put((k + w) * b, clack(1.15 + x * 0.2, 1.3), 0.36 * g, x); if (k % 4 === 2) dry.put((k + w) * b, clack(1.05, 1.2), 0.24 * g, x); }
    }
    for (const w of [15, 31, 47, 63]) { flutter(dryFull, w * b, b * 0.95, 12, 0.3, { from: 0.4, to: 1, tone: 1.1 }); flutter(dry, (w + 0.2) * b, b * 0.7, 5, 0.17); }
    room(calm, 0.035, 0.7); room(full, 0.028, 0.7);
    return [calm.add(dry), full.add(dryFull)];
  },
  intro(b) { const t = new Tape(b * 4); flutter(t, 0, b * 3, 28, 0.34, { from: 1, to: 0.25, curve: 1.5, tone: 1.1 }); [36, 38, 40].forEach((n, i) => t.put((1 + i) * b, upright(n, b * 0.9), 0.42)); [64, 67, 72].forEach((n, i) => t.put((2 + i * 0.5) * b, vibes(n, b), 0.12, 0.2)); return room(t, 0.03, 0.7); },
  tone: (n, len) => vibes(n, len),
};

// ── Los efectos, cada uno en su hueco ─────────────────────────────────────
function effects(style) {
  const all = new Tape(SLOT * NAMES.length), { tone, chime, ladder } = style;
  NAMES.forEach((name, i) => {
    const t = new Tape(SLOT - LEAD - 0.03), step = name.startsWith("tick") ? +name.slice(4) : -1;
    if (name.startsWith("hover")) t.put(0, clack(1.2 + 0.18 * +name.slice(5), 1.4), 0.09);
    else if (name === "select") { t.put(0, clack(1, 1), 0.6); t.put(0.055, clack(1.2, 0.8), 0.4, 0.2); t.put(0.03, tone(chime[2], 0.25), 0.16); }
    else if (name === "shift") { flutter(t, 0, 0.75, 46, 0.36, { from: 1, to: 0.35 }); chime.slice(0, 3).forEach((n, k) => t.put(0.16 + k * 0.09, tone(n + 12, 0.4), 0.13, k * 0.3 - 0.3)); }
    else if (name === "start") { flutter(t, 0, 0.5, 22, 0.3, { from: 0.5, to: 1 }); chime.forEach((n, k) => t.put(0.1 + k * 0.13, tone(n + 12, 0.5), 0.17, k * 0.25 - 0.4)); t.put(0.1, sub(chime[0] - 24, 0.9), 0.3); }
    else if (step >= 0) { for (let k = 0; k < 3; k++) t.put(k * 0.05, clack(0.95 + k * 0.12, 1), 0.3 - k * 0.05, k * 0.3 - 0.3); t.put(0.1, tone(ladder[step], 0.3), 0.12); }
    else if (name === "done") {
      // Todo el tablero voltea y sale el sol.
      flutter(t, 0, 1.15, 110, 0.36, { from: 0.7, to: 0.9 }); t.put(1.17, clack(0.8, 0.8), 0.8);
      chime.forEach((n, k) => { t.put(1.17 + k * 0.05, tone(n + 12, 1.5), 0.2, k * 0.3 - 0.45); t.put(1.17, pad(n, 0.9), 0.12, 0.45 - k * 0.3); }); t.put(1.17, sub(chime[0] - 12, 1.5), 0.4); t.put(1.17, kick(), 0.4);
    } else if (name === "back") [2, 1, 0].forEach((k, j) => { t.put(j * 0.1, clack(1 - j * 0.12, 1), 0.4); t.put(j * 0.1, tone(chime[k], 0.2), 0.16); });
    else {
      // El tren sale: la vía se acelera, pasa, y queda el acorde.
      t.put(0, rush(1.5), 0.34); let w = 0, gap = 0.2, k = 0; while (w < 1.4) { t.put(w, clack(0.9 + w * 0.2, 1), 0.5, noise() * 0.5); t.put(w + gap * 0.3, clack(1.1, 1.2), 0.3, noise() * 0.5); w += gap; gap = Math.max(0.055, gap * 0.87); k++; }
      flutter(t, 0.7, 0.75, 44, 0.32, { from: 0.4, to: 1 }); t.put(1.5, kick(), 0.6); t.put(1.5, clack(0.8, 0.8), 0.8); t.put(1.5, sub(chime[0] - 12, 1.2), 0.42);
      [...chime, chime[1] + 12].forEach((n, j) => { t.put(1.5 + j * 0.035, tone(n + 12, 0.8), 0.18, j * 0.22 - 0.44); t.put(1.5, pad(n, 0.4), 0.13, 0.44 - j * 0.22); });
    }
    room(t, 0.03, 0.7);
    // Termina dentro de su hueco, sin corte.
    const out = Math.round(0.35 * SR); for (let k = 0; k < out; k++) { const g = k / out; t.l[t.n - 1 - k] *= g; t.r[t.n - 1 - k] *= g; }
    const a = Math.round((i * SLOT + LEAD) * SR); all.l.set(t.l, a); all.r.set(t.r, a);
  });
  return all;
}

// ── A disco ───────────────────────────────────────────────────────────────
const raw = (t) => { const d = new Float32Array(t.n * 2); for (let i = 0; i < t.n; i++) { d[i * 2] = t.l[i]; d[i * 2 + 1] = t.r[i]; } return Buffer.from(d.buffer); };
const run = (args, input) => { const r = spawnSync("ffmpeg", ["-hide_banner", "-nostats", "-y", "-f", "f32le", "-ar", `${SR}`, "-ac", "2", "-i", "-", ...args], { input, maxBuffer: 1 << 28 }); if (r.status) throw new Error(`${r.stderr}`); return `${r.stderr}`; };
const loud = (t) => +run(["-af", "ebur128", "-f", "null", "-"], raw(t)).match(/I:\s+(-?[\d.]+) LUFS(?![\s\S]*I:\s+-?[\d.]+ LUFS)/)[1];
const scale = (t, g) => { for (let i = 0; i < t.n; i++) { t.l[i] = Math.tanh(t.l[i] * g); t.r[i] = Math.tanh(t.r[i] * g); } return t; };
const peak = (t) => { let p = 0; for (let i = 0; i < t.n; i++) p = Math.max(p, Math.abs(t.l[i]), Math.abs(t.r[i])); return p; };
const save = (t, file, rate) => run(["-c:a", "aac", "-b:a", rate, "-map_metadata", "-1", file], raw(t));

for (const [name, style] of Object.entries({ moderno, cartel })) {
  if (process.argv[2] && process.argv[2] !== name) continue;
  seed = 9;
  const out = join(import.meta.dir, "..", "Assets", name), b = 60 / style.bpm; mkdirSync(out, { recursive: true });
  const start = style.intro(b), loops = style.song(b);
  loops.forEach((loop, i) => {
    const t = new Tape(b * 68 + 0.6), a = start.n; t.l.set(start.l); t.r.set(start.r);
    for (let k = a; k < t.n; k++) { t.l[k] = loop.l[(k - a) % loop.n]; t.r[k] = loop.r[(k - a) % loop.n]; }
    // El final de la entrada se junta con la cola del ciclo, sin escalón.
    for (let k = 0; k < 2205; k++) { const x = k / 2205, j = a - 2205 + k; t.l[j] = t.l[j] * (1 - x) + loop.l[loop.n - 2205 + k] * x; t.r[j] = t.r[j] * (1 - x) + loop.r[loop.n - 2205 + k] * x; }
    scale(t, 10 ** ((-25.5 - loud(t)) / 20)); const file = ["calma.m4a", "lleno.m4a"][i]; save(t, join(out, file), "160k");
    console.log(name, file, `${loud(t)} LUFS`, `pico ${peak(t).toFixed(2)}`, `${(t.n / SR).toFixed(2)} s`);
  });
  const fx = effects(style); scale(fx, 0.9); save(fx, join(out, "efectos.m4a"), "112k"); console.log(name, "efectos", `pico ${peak(fx).toFixed(2)}`, `${(fx.n / SR).toFixed(1)} s`);
}
