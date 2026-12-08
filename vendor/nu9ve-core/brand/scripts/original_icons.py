"""Íconos originales (nu9ve-icon-v1 §3): el throwback de cada app, en el material de su país y su época.

Comparten con los Bender la loseta, la sombra y un grano de impresión; lo demás es de cada una.
Fractos no tiene original: ya lleva un ícono por tema. Lo usa make-icons.py; no escribe nada por sí solo.
Los textos son trazados de fuentes OFL (brand/fonts.json, §7 del contrato): no dependen de nada instalado.
"""
import math
import os

from PIL import Image

import text_paths as tp

N9V = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sources", "n9v.png")  # el 9 del MNIST de nu9ve.xyz

BAYER8 = [[0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26], [12, 44, 4, 36, 14, 46, 6, 38],
          [60, 28, 52, 20, 62, 30, 54, 22], [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25],
          [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21]]


def P(pts):
    return " ".join(f"{x:.1f},{y:.1f}" for x, y in pts)


def frame(key, body, grain=0.10, grain_color="#000", seed=3, freq=0.9, extra_defs=""):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs>
  <clipPath id="{key}-t"><rect x="100" y="100" width="824" height="824" rx="186"/></clipPath>
  <filter id="{key}-drop" x="-200" y="-200" width="1424" height="1424" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="18"/></filter>
  <filter id="{key}-grain" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">
    <feTurbulence type="fractalNoise" baseFrequency="{freq}" numOctaves="2" seed="{seed}" result="n"/>
    <feColorMatrix in="n" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 1.6 -0.55"/>
  </filter>
  <linearGradient id="{key}-rim" x1="0" y1="100" x2="0" y2="924" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#fff" stop-opacity="0.35"/><stop offset="0.4" stop-color="#fff" stop-opacity="0.04"/><stop offset="1" stop-color="#000" stop-opacity="0.25"/></linearGradient>
  {extra_defs}
</defs>
<rect x="100" y="118" width="824" height="824" rx="186" fill="#000" opacity="0.4" filter="url(#{key}-drop)"/>
<g clip-path="url(#{key}-t)">
{body}
<g opacity="{grain}"><rect x="100" y="100" width="824" height="824" fill="{grain_color}" filter="url(#{key}-grain)"/></g>
</g>
<rect x="101.5" y="101.5" width="821" height="821" rx="184.5" fill="none" stroke="url(#{key}-rim)" stroke-width="3"/>
</svg>'''


# ---------- nüün: cartel suizo (estilo tipográfico internacional) ----------
def r_nuun():
    paper, ink, amber = "#EEEAE0", "#141414", "#F2A93B"
    b = f'<rect x="100" y="100" width="824" height="824" fill="{paper}"/>'
    # retícula de 6 columnas, como en un cartel
    for i in range(1, 6):
        x = 100 + 824 / 6 * i
        b += f'<line x1="{x:.1f}" y1="100" x2="{x:.1f}" y2="924" stroke="{ink}" stroke-opacity="0.07" stroke-width="2"/>'
    b += f'<circle cx="700" cy="330" r="190" fill="{amber}"/>'
    # tres carriles en diagonal: el flujo que entra y sale ordenado
    for k in range(3):
        o = k * 54
        b += f'<line x1="{180+o}" y1="100" x2="{640+o}" y2="560" stroke="{ink}" stroke-width="20"/>'
    b += tp.path("instrument-sans", "nü", 440, 148, 884, ink, spacing=-26, axes={"wght": 700, "wdth": 100})
    b += f'<rect x="700" y="842" width="14" height="14" fill="{ink}"/>'
    b += tp.path("instrument-sans", "media 9", 22, 726, 856, ink, axes={"wght": 500, "wdth": 100})
    return frame("r-nuun", b, 0.08)


# ---------- nove: carta náutica con carabela ----------
def caravel(cx, base, ink, sail):
    s = ''
    hull = f'M{cx-210} {base-40} Q{cx-170} {base+40} {cx-40} {base+44} L{cx+120} {base+44} Q{cx+220} {base+30} {cx+240} {base-70} L{cx+170} {base-40} Z'
    s += f'<path d="{hull}" fill="{ink}"/>'
    for k in range(5):
        s += f'<line x1="{cx-150+k*60}" y1="{base-20}" x2="{cx-170+k*60}" y2="{base+36}" stroke="{sail}" stroke-width="3" opacity="0.5"/>'
    # mástiles y velas latinas (triángulos), sin cruces
    for mx, top, w in ((cx - 70, base - 330, 200), (cx + 90, base - 270, 160)):
        s += f'<line x1="{mx}" y1="{base-30}" x2="{mx}" y2="{top}" stroke="{ink}" stroke-width="8"/>'
        s += f'<line x1="{mx-w*0.55}" y1="{base-60}" x2="{mx+w*0.5}" y2="{top-30}" stroke="{ink}" stroke-width="6"/>'
        tri = [(mx + w * 0.5, top - 30), (mx - w * 0.55, base - 60), (mx + 6, base - 46)]
        s += f'<polygon points="{P(tri)}" fill="{sail}" stroke="{ink}" stroke-width="6" stroke-linejoin="round"/>'
        for h in range(1, 4):
            t = h / 4
            a = (tri[0][0] + (tri[1][0] - tri[0][0]) * t, tri[0][1] + (tri[1][1] - tri[0][1]) * t)
            bpt = (tri[0][0] + (tri[2][0] - tri[0][0]) * t, tri[0][1] + (tri[2][1] - tri[0][1]) * t)
            s += f'<line x1="{a[0]:.1f}" y1="{a[1]:.1f}" x2="{bpt[0]:.1f}" y2="{bpt[1]:.1f}" stroke="{ink}" stroke-width="2.5" opacity="0.55"/>'
        s += f'<path d="M{mx} {top} l46 10 l-46 12 z" fill="#B0362A"/>'
    return s


def r_nove():
    parch, ink, sea = "#E9D9B4", "#3A2A1A", "#2F5D7C"
    b = f'<rect x="100" y="100" width="824" height="824" fill="{parch}"/>'
    b += f'<rect x="100" y="100" width="824" height="824" fill="url(#r-nove-stain)"/>'
    # loxodromias desde una rosa fuera de centro
    ox, oy = 268, 300
    for i in range(32):
        a = math.radians(i * 360 / 32)
        b += (f'<line x1="{ox}" y1="{oy}" x2="{ox+1400*math.cos(a):.1f}" y2="{oy+1400*math.sin(a):.1f}" '
              f'stroke="{"#B0362A" if i % 8 == 0 else ink}" stroke-width="{2.5 if i % 4 == 0 else 1.5}" opacity="{0.55 if i % 4 == 0 else 0.3}"/>')
    # rosa pequeña
    for i in range(8):
        a = math.radians(i * 45 - 90)
        R = 92 if i % 2 == 0 else 54
        p1 = (ox + R * math.cos(a), oy + R * math.sin(a))
        l = (ox + 16 * math.cos(a - math.pi / 2), oy + 16 * math.sin(a - math.pi / 2))
        r = (ox + 16 * math.cos(a + math.pi / 2), oy + 16 * math.sin(a + math.pi / 2))
        b += f'<polygon points="{P([p1, l, (ox, oy)])}" fill="{ink}"/><polygon points="{P([p1, r, (ox, oy)])}" fill="{parch}" stroke="{ink}" stroke-width="2"/>'
    b += f'<circle cx="{ox}" cy="{oy}" r="62" fill="none" stroke="{ink}" stroke-width="2.5"/>'
    # mar: olas grabadas
    for k in range(6):
        y = 760 + k * 30
        d = f'M100 {y}' + ''.join(f' q30 -{14 - k} 60 0 t60 0' for _ in range(15))
        b += f'<path d="{d}" fill="none" stroke="{sea}" stroke-width="3.5" opacity="{0.85 - k*0.1:.2f}"/>'
    b += caravel(560, 760, ink, "#F3E8CF")
    b += tp.path("libre-baskerville-italic", "nove", 66, 848, 214, ink, "end", axes={"wght": 500})
    defs = (f'<radialGradient id="r-nove-stain" cx="760" cy="300" r="620" gradientUnits="userSpaceOnUse">'
            f'<stop offset="0" stop-color="#fff6dc" stop-opacity="0.5"/><stop offset="1" stop-color="#7a5524" stop-opacity="0.35"/></radialGradient>')
    return frame("r-nove", b, 0.16, "#5a3d1a", extra_defs=defs)


# ---------- Stalker: cartel constructivista ----------
def r_stalker():
    paper, ink, red = "#E8DFCB", "#151311", "#D3261F"
    b = f'<rect x="100" y="100" width="824" height="824" fill="{paper}"/>'
    b += f'<circle cx="440" cy="470" r="250" fill="{red}"/>'
    b += f'<g transform="rotate(-32 512 512)"><rect x="-60" y="610" width="1200" height="96" fill="{ink}"/>' \
         + tp.path("oswald", "devyat · rec", 64, 300, 680, paper, spacing=10, axes={"wght": 500}) + '</g>'
    b += f'<rect x="690" y="180" width="150" height="150" fill="{ink}"/>'
    b += f'<rect x="740" y="380" width="100" height="24" fill="{red}"/>'
    return frame("r-stalker", b, 0.14)


# ---------- SoundBender: osciloscopio de fósforo ----------
def r_soundbender():
    case, screen, ph = "#CFC6B2", "#0E1A0C", "#9CFF5A"
    b = f'<rect x="100" y="100" width="824" height="824" fill="url(#r-sb-case)"/>'
    b += f'<rect x="182" y="170" width="660" height="520" rx="70" fill="#2a2620"/>'
    b += f'<rect x="206" y="194" width="612" height="472" rx="56" fill="url(#r-sb-screen)"/>'
    for i in range(1, 8):
        x = 206 + 612 / 8 * i
        b += f'<line x1="{x:.1f}" y1="200" x2="{x:.1f}" y2="660" stroke="{ph}" stroke-opacity="0.13" stroke-width="2"/>'
    for j in range(1, 6):
        y = 194 + 472 / 6 * j
        b += f'<line x1="210" y1="{y:.1f}" x2="814" y2="{y:.1f}" stroke="{ph}" stroke-opacity="0.13" stroke-width="2"/>'
    pts = []
    for i in range(300):
        t = i / 299
        x = 240 + t * 540
        env = math.sin(math.pi * t / 0.6) if t < 0.6 else 0
        y = 470 - (t ** 3) * 210 - 70 * env * math.sin(t * 2 * math.pi * 6)
        pts.append((x, y))
    b += f'<g filter="url(#r-sb-glow)"><polyline points="{P(pts)}" fill="none" stroke="{ph}" stroke-width="10" stroke-linecap="round"/></g>'
    b += f'<polyline points="{P(pts)}" fill="none" stroke="#E8FFD8" stroke-width="4" stroke-linecap="round"/>'
    for i in range(1, 300, 2):
        y = 194 + i * 1.6
        if y > 666:
            break
        b += f'<line x1="206" y1="{y:.1f}" x2="818" y2="{y:.1f}" stroke="#000" stroke-opacity="0.18" stroke-width="1.6"/>'
    for kx in (300, 512, 724):
        b += f'<circle cx="{kx}" cy="800" r="52" fill="#2a2620"/><circle cx="{kx}" cy="800" r="40" fill="#4a443a"/><line x1="{kx}" y1="800" x2="{kx+22}" y2="772" stroke="#E8E1D0" stroke-width="7" stroke-linecap="round"/>'
    defs = (f'<linearGradient id="r-sb-case" x1="0" y1="100" x2="0" y2="924" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#DDD5C2"/><stop offset="1" stop-color="#B9AF98"/></linearGradient>'
            f'<radialGradient id="r-sb-screen" cx="512" cy="430" r="380" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#1d3518"/><stop offset="1" stop-color="{screen}"/></radialGradient>'
            f'<filter id="r-sb-glow" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="10"/></filter>')
    return frame("r-sb", b, 0.10, extra_defs=defs)


# ---------- Clipper: terminal ámbar ----------
def r_clipper():
    amber, bg = "#FFB547", "#140D05"
    b = f'<rect x="100" y="100" width="824" height="824" fill="url(#r-cl-bg)"/>'
    lines = [("$ clipper cut", 1, 84, None), ("track 1", 0.7, 64, 0.62), ("track 2", 0.7, 64, 0.38), ("track 3", 0.7, 64, 0.5),
             ("00:09:00:00", 1, 84, None)]
    for k, (txt, op, size, cut) in enumerate(lines):
        y = 290 + k * 112
        x = 180 if cut is None else 210
        b += tp.path("vt323", txt, size, x, y, amber, extra=f'opacity="{op}" filter="url(#r-cl-glow)"')
        b += tp.path("vt323", txt, size, x, y, "#FFE3B0", extra=f'opacity="{op}"')
        if cut is not None:
            # la pista y el corte que la parte
            x0, x1 = 450, 840
            xc = x0 + (x1 - x0) * cut
            for a, z in ((x0, xc - 14), (xc + 14, x1)):
                b += f'<line x1="{a:.0f}" y1="{y-18}" x2="{z:.0f}" y2="{y-18}" stroke="{amber}" stroke-width="8" opacity="{op}"/>'
            b += f'<line x1="{xc-10:.0f}" y1="{y-2}" x2="{xc+10:.0f}" y2="{y-34}" stroke="#FFE3B0" stroke-width="5" opacity="{op}"/>'
    cursor = 180 + tp.width("vt323", "00:09:00:00", 84) + 14
    b += f'<rect x="{cursor:.0f}" y="{290 + 4*112 - 58}" width="36" height="62" fill="{amber}"/>'
    for y in range(100, 924, 6):
        b += f'<rect x="100" y="{y}" width="824" height="2.4" fill="#000" opacity="0.28"/>'
    defs = (f'<radialGradient id="r-cl-bg" cx="512" cy="512" r="600" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#2a1a08"/><stop offset="1" stop-color="{bg}"/></radialGradient>'
            f'<filter id="r-cl-glow" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="9"/></filter>')
    return frame("r-cl", b, 0.08, "#fff", extra_defs=defs)


# ---------- curado: sonidero 1 bit ----------
FONT5 = {
    'c': ['00000', '00000', '01111', '10000', '10000', '10000', '01111'],
    'u': ['00000', '00000', '10001', '10001', '10001', '10011', '01101'],
    'r': ['00000', '00000', '10110', '11001', '10000', '10000', '10000'],
    'a': ['00000', '00000', '01110', '00001', '01111', '10001', '01111'],
    'd': ['00001', '00001', '01101', '10011', '10001', '10001', '01111'],
    'o': ['00000', '00000', '01110', '10001', '10001', '10001', '01110'],
    'C': ["01111", "10000", "10000", "10000", "10000", "10000", "01111"],
    'U': ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    'R': ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    'A': ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    'D': ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    'O': ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
}


def pixtext(txt, x0, y0, px, fill):
    s = ''
    for k, ch in enumerate(txt):
        for j, row in enumerate(FONT5[ch]):
            for i, v in enumerate(row):
                if v == "1":
                    s += f'<rect x="{x0 + (k*6+i)*px}" y="{y0 + j*px}" width="{px}" height="{px}" fill="{fill}"/>'
    return s


def r_curado():
    bg, coral, cream = "#170A0A", "#FF6A55", "#FFD9C7"
    cell = 16
    b = f'<rect x="100" y="100" width="824" height="824" fill="{bg}"/>'
    # bocina de sonidero: gabinete, cono con dither y estrellas
    b += f'<rect x="236" y="196" width="552" height="552" rx="20" fill="none" stroke="{coral}" stroke-width="16"/>'
    cx, cy = 512, 472
    for j in range(0, 600 // cell):
        for i in range(0, 600 // cell):
            x = 212 + i * cell + cell / 2
            y = 172 + j * cell + cell / 2
            d = math.hypot(x - cx, y - cy)
            if d > 236:
                continue
            ring = 0.5 + 0.5 * math.cos(d / 236 * math.pi * 3.2)
            light = 0.35 + 0.65 * (1 - d / 236) * (0.6 + 0.4 * ring)
            if (BAYER8[j % 8][i % 8] + 0.5) / 64 < light:
                b += f'<rect x="{x-cell/2+1:.0f}" y="{y-cell/2+1:.0f}" width="{cell-2}" height="{cell-2}" fill="{coral}"/>'
    b += f'<circle cx="{cx}" cy="{cy}" r="70" fill="{bg}"/><circle cx="{cx}" cy="{cy}" r="44" fill="{cream}"/>'
    for (sx, sy) in ((180, 170), (840, 220), (810, 760)):
        b += f'<path d="M{sx} {sy-34} L{sx+8} {sy-8} L{sx+34} {sy} L{sx+8} {sy+8} L{sx} {sy+34} L{sx-8} {sy+8} L{sx-34} {sy} L{sx-8} {sy-8} Z" fill="{cream}"/>'
    b += pixtext("curado", 512 - 35 * 12 / 2 + 6, 790, 12, cream)
    return frame("r-cu", b, 0.0)


# ---------- neuf: cartela de cine mudo ----------
def r_neuf():
    b = f'<rect x="100" y="100" width="824" height="824" fill="url(#r-ne-bg)"/>'
    b += f'<rect x="170" y="200" width="684" height="624" fill="none" stroke="#EDE9E0" stroke-width="5"/>'
    b += f'<rect x="188" y="218" width="648" height="588" fill="none" stroke="#EDE9E0" stroke-width="1.6"/>'
    for (x, y, sx, sy) in ((188, 218, 1, 1), (836, 218, -1, 1), (188, 806, 1, -1), (836, 806, -1, -1)):
        b += f'<path d="M{x} {y+sy*60} Q{x+sx*10} {y+sy*10} {x+sx*60} {y}" fill="none" stroke="#EDE9E0" stroke-width="3"/>'
    b += tp.path("bodoni-moda", "n° 9", 46, 512, 372, "#EDE9E0", "middle", spacing=14, axes={"opsz": 46, "wght": 400})
    b += f'<line x1="430" y1="402" x2="594" y2="402" stroke="#EDE9E0" stroke-width="2"/>'
    b += tp.path("bodoni-moda-italic", "neuf", 230, 512, 628, "#F5F2EA", "middle", axes={"opsz": 96, "wght": 400})
    b += tp.path("bodoni-moda", "fin", 30, 512, 726, "#BDB8AD", "middle", spacing=12, axes={"opsz": 30, "wght": 400})
    for x, o in ((300, 0.25), (622, 0.18), (760, 0.12)):
        b += f'<line x1="{x}" y1="100" x2="{x+6}" y2="924" stroke="#fff" stroke-width="2" opacity="{o}"/>'
    defs = ('<radialGradient id="r-ne-bg" cx="512" cy="480" r="620" gradientUnits="userSpaceOnUse">'
            '<stop offset="0" stop-color="#2b2a28"/><stop offset="1" stop-color="#050505"/></radialGradient>')
    return frame("r-ne", b, 0.28, "#fff", seed=9, freq=1.1, extra_defs=defs)


# ---------- kyū: washi y sello hanko ----------
def r_kyu():
    washi, red, sumi = "#F1ECE1", "#D2402A", "#1E1B18"
    b = f'<rect x="100" y="100" width="824" height="824" fill="{washi}"/>'
    b += f'<rect x="100" y="100" width="824" height="824" fill="#000" opacity="0.12" filter="url(#r-ky-fiber)"/>'
    # ensō de sumi
    b += (f'<path d="M700 300 A250 250 0 1 0 760 520" fill="none" stroke="{sumi}" stroke-width="34" stroke-linecap="round" '
          f'opacity="0.85" filter="url(#r-ky-rough)"/>')
    b += f'<g transform="rotate(-4 560 590)" filter="url(#r-ky-rough)"><rect x="410" y="440" width="300" height="300" rx="22" fill="{red}"/>' \
         f'<rect x="432" y="462" width="256" height="256" rx="10" fill="none" stroke="{washi}" stroke-width="8"/>' \
         + tp.path("shippori-mincho-bold", "九", 230, 560, 672, washi, "middle") + '</g>'
    for k, ch in enumerate("キュー"):
        y = 250 + k * 52
        # en vertical, la barra larga se escribe de arriba abajo
        turn = f'transform="rotate(90 228 {y - 15})"' if ch == "ー" else ""
        b += tp.path("shippori-mincho-bold", ch, 44, 228, y, sumi, "middle", extra=f'opacity="0.8" {turn}')
    defs = ('<filter id="r-ky-rough" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">'
            '<feTurbulence type="fractalNoise" baseFrequency="0.05" numOctaves="3" seed="4" result="t"/>'
            '<feDisplacementMap in="SourceGraphic" in2="t" scale="10" xChannelSelector="R" yChannelSelector="G"/></filter>'
            '<filter id="r-ky-fiber" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">'
            '<feTurbulence type="fractalNoise" baseFrequency="0.012 0.18" numOctaves="3" seed="2" result="f"/>'
            '<feColorMatrix in="f" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 2.2 -1.1"/></filter>')
    return frame("r-ky", b, 0.07, extra_defs=defs)


# ---------- jiu: el 九 de un tipo móvil, en azul 青花 sobre porcelana ----------
def r_jiu():
    porcelain, cobalt, deep = "#F4F6F8", "#2F5BD3", "#1C3A8F"
    b = f'<rect x="100" y="100" width="824" height="824" fill="url(#r-ji-glaze)"/>'
    # el borde de un plato de 青花: dos líneas y una greca de nubes en la orilla
    b += f'<rect x="150" y="150" width="724" height="724" rx="140" fill="none" stroke="{cobalt}" stroke-width="10" opacity="0.85"/>'
    b += f'<rect x="176" y="176" width="672" height="672" rx="118" fill="none" stroke="{cobalt}" stroke-width="4" opacity="0.7"/>'
    # nubes ruyi de 青花 en las cuatro esquinas, dentro del borde
    for cx, cy, turn in ((262, 262, 0), (762, 262, 90), (762, 762, 180), (262, 762, 270)):
        b += (f'<path d="M-34 10 a24 24 0 0 1 22 -40 a26 26 0 0 1 46 6 a22 22 0 0 1 -4 42" fill="none" stroke="{cobalt}" '
              f'stroke-width="7" stroke-linecap="round" opacity="0.7" transform="translate({cx} {cy}) rotate({turn - 45})"/>')
    # el tipo móvil: el bloque entintado, con su muesca, y el 九 impreso en blanco de porcelana
    b += f'<g filter="url(#r-ji-ink)"><rect x="332" y="300" width="360" height="360" rx="20" fill="{cobalt}"/>'
    b += f'<rect x="352" y="320" width="320" height="320" rx="10" fill="none" stroke="{porcelain}" stroke-width="5" opacity="0.6"/>'
    b += tp.path("lxgw-wenkai-tc", "九", 270, 512, 582, porcelain, "middle") + '</g>'
    b += tp.path("lxgw-wenkai-tc", "jiu", 60, 512, 762, deep, "middle", spacing=6)
    defs = ('<radialGradient id="r-ji-glaze" cx="470" cy="420" r="640" gradientUnits="userSpaceOnUse">'
            f'<stop offset="0" stop-color="#FFFFFF"/><stop offset="0.7" stop-color="{porcelain}"/><stop offset="1" stop-color="#DCE3EC"/></radialGradient>'
            '<filter id="r-ji-ink" x="0" y="0" width="1024" height="1024" filterUnits="userSpaceOnUse">'
            '<feTurbulence type="fractalNoise" baseFrequency="0.09" numOctaves="2" seed="7" result="t"/>'
            '<feDisplacementMap in="SourceGraphic" in2="t" scale="5" xChannelSelector="R" yChannelSelector="G"/></filter>')
    return frame("r-ji", b, 0.06, extra_defs=defs)


# ---------- nu9ve: el 9 del MNIST ----------
def r_nu9ve():
    im = Image.open(N9V).convert("L").resize((28, 28), Image.BOX)
    b = f'<rect x="100" y="100" width="824" height="824" fill="#050505"/>'
    px = 24
    x0, y0 = 512 - 14 * px, 512 - 14 * px
    for y in range(28):
        for x in range(28):
            v = im.getpixel((x, y))
            if v > 12:
                b += f'<rect x="{x0+x*px}" y="{y0+y*px}" width="{px}" height="{px}" fill="rgb({v},{v},{v})"/>'
    b += tp.path("vt323", "label: 9 · p=0.99", 34, 180, 886, "#6f6f6f")
    return frame("r-n9", b, 0.0)


ORIGINALS = [("nuun", r_nuun), ("nove", r_nove), ("stalker", r_stalker), ("soundbender", r_soundbender),
         ("clipper", r_clipper), ("curado", r_curado), ("neuf", r_neuf), ("kyu", r_kyu), ("jiu", r_jiu),
         ("nu9ve", r_nu9ve)]
