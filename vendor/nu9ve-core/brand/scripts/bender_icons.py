"""Íconos Bender (nu9ve-icon-v1 §2): el chasis común y el glifo de cada app.

Loseta casi negra teñida del acento, brillo central, grano Bayer 4×4, retícula de 3×3 puntos,
glifo de línea que brilla (neón) y borde de vidrio. Sale del ícono de Mac de Fractos.
Cada glifo se dibuja en blanco (forma) y negro (corte) sobre 1024×1024 y se usa como máscara.
Lo usa make-icons.py; no escribe nada por sí solo.
"""
import math
import os
import re

import text_paths

SOURCES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sources")
FRACTO = os.path.join(SOURCES, "fracto.svg")  # el cristal de Fractos, copiado de nu9ve.xyz (su dueño)
C = 512
DASH1 = 'stroke-dasharray="2 40"'
DASH2 = 'stroke-dasharray="18 22"'


def mix(a, b, t):
    a = [int(a[i:i + 2], 16) for i in (1, 3, 5)]
    b = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return '#' + ''.join(f'{round(x + (y - x) * t):02x}' for x, y in zip(a, b))


def P(pts):
    return " ".join(f"{x:.1f},{y:.1f}" for x, y in pts)


def rot(x, y, deg, cx=C, cy=C):
    r = math.radians(deg)
    dx, dy = x - cx, y - cy
    return cx + dx * math.cos(r) - dy * math.sin(r), cy + dx * math.sin(r) + dy * math.cos(r)


def L(sw, extra=""):
    """atributos de línea: blanco en la máscara"""
    return f'fill="none" stroke="#fff" stroke-width="{sw}" stroke-linejoin="round" stroke-linecap="round" {extra}'


def ngon(cx, cy, r, n, a0):
    return [(cx + r * math.cos(math.radians(a0 + 360 / n * i)), cy + r * math.sin(math.radians(a0 + 360 / n * i))) for i in range(n)]


def LB(sw):
    return L(sw).replace('fill="none"', 'fill="#000"')


def star(cx, cy, R, r, n, a0):
    pts = []
    for i in range(2 * n):
        rad = R if i % 2 == 0 else r
        a = math.radians(a0 + 180 / n * i)
        pts.append((cx + rad * math.cos(a), cy + rad * math.sin(a)))
    return pts


BAYER4 = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


BAYER8 = [[0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26], [12, 44, 4, 36, 14, 46, 6, 38],
          [60, 28, 52, 20, 62, 30, 54, 22], [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25],
          [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21]]


def dither_disc(cx, cy, r_in, r_out, cell, light, gap_from=None, gap_to=None):
    """pixeles Bayer 8x8: más densos cerca de la 'luz' (ángulo light, en grados)"""
    s = ''
    n = int((r_out * 2) / cell) + 2
    for j in range(n):
        for i in range(n):
            x = cx - r_out + i * cell + cell / 2
            y = cy - r_out + j * cell + cell / 2
            d = math.hypot(x - cx, y - cy)
            if d < r_in or d > r_out:
                continue
            ang = math.degrees(math.atan2(y - cy, x - cx)) % 360
            if gap_from is not None and (gap_from <= ang <= gap_to or gap_from <= ang + 360 <= gap_to):
                continue
            diff = abs((ang - light + 180) % 360 - 180) / 180  # 0 cerca de la luz
            v = 1 - 0.85 * diff
            if (BAYER8[j % 8][i % 8] + 0.5) / 64 < v:
                s += f'<rect x="{x-cell*0.42:.1f}" y="{y-cell*0.42:.1f}" width="{cell*0.84:.1f}" height="{cell*0.84:.1f}" fill="#fff"/>'
    return s


# ---------------- glifos (sw = grosor de la línea) ----------------

def g_nu9ve(sw):
    o = ngon(512, 408, 196, 8, 22.5)
    i = ngon(512, 408, 84, 8, 22.5)
    s = f'<polygon {L(sw)} points="{P(o)}"/><polygon {L(sw)} points="{P(i)}"/>'
    for a, b in zip(o, i):
        s += f'<line {L(sw*0.55)} x1="{a[0]:.1f}" y1="{a[1]:.1f}" x2="{b[0]:.1f}" y2="{b[1]:.1f}"/>'
    # la cola: una hoja facetada que sale del lado derecho del óvalo
    e = (o[0][0] * 0.6 + o[1][0] * 0.4, o[0][1] * 0.6 + o[1][1] * 0.4)
    tail = [o[0], (708, 630), (650, 768), (526, 834), (404, 842), (546, 772), (614, 664), e]
    s += f'<polyline {L(sw)} points="{P(tail)}"/>'
    s += f'<line {L(sw*0.55)} x1="708" y1="630" x2="614" y2="664"/><line {L(sw*0.55)} x1="650" y1="768" x2="546" y2="772"/>'
    return s


def g_bender(sw):
    s = (f'<path {L(sw)} d="M236 652 L520 652 C650 652 742 560 742 420 L742 310 L790 236 L838 310 L838 420 '
         f'C838 620 710 748 520 748 L236 748 Z"/>')
    s += f'<path {L(sw*0.5, DASH1)} d="M262 700 L520 700 C680 700 790 590 790 420 L790 300"/>'
    return s


def u_lanes(sw):
    s = ''
    for k, off in enumerate((-58, 0, 58)):
        x0, x1 = 352 + off, 672 - off
        rr = (x1 - x0) / 2
        s += f'<path {L(sw*0.8 if k != 1 else sw)} d="M{x0} 420 L{x0} 560 A{rr} {rr} 0 0 0 {x1} 560 L{x1} 420"/>'
    for (x, y) in ((352, 480), (672, 530)):
        s += f'<circle fill="#fff" cx="{x}" cy="{y}" r="{sw*0.9:.1f}"/>'
    return s


def open_folder(cx, cy, sw):
    x0, x1, t, b = cx - 66, cx + 56, cy - 46, cy + 46
    back = f'<polyline {L(sw)} points="{x0},{b} {x0},{t} {x0+38},{t} {x0+50},{t+14} {x1},{t+14} {x1},{cy-8}"/>'
    front = f'<polygon {L(sw)} points="{x0},{b} {x0+20},{cy-8} {x1+18},{cy-8} {x1-2},{b}"/>'
    return back + front


def closed_folder(cx, cy, sw, flat):
    x0, x1 = cx - 62, cx + 62
    if flat:
        t, b = cy - 4, cy + 22
    else:
        t, b = cy - 34, cy + 46
    tab = f'<polyline {L(sw)} points="{x0},{t} {x0},{t-16} {x0+38},{t-16} {x0+50},{t}"/>'
    body = f'<rect {L(sw)} x="{x0}" y="{t}" width="{x1-x0}" height="{b-t}" rx="10"/>'
    return tab + body


def g_nuun(sw):
    """MediaBender: una ü de tres carriles; sus puntos son dos carpetas, una abierta y otra cerrada (un guiño)."""
    return u_lanes(sw) + open_folder(420, 270, sw * 0.7) + closed_folder(610, 280, sw * 0.7, False)


def g_nove(sw):
    s = f'<circle {L(sw*0.6)} cx="512" cy="512" r="200"/>'
    small = star(C, C, 170, 52, 4, -45)
    s += f'<polygon {L(sw*0.7)} points="{P(small)}"/>'
    big = star(C, C, 300, 64, 4, -90)
    s += f'<polygon {LB(sw)} points="{P(big)}"/>'
    for k in range(0, 8, 2):
        s += f'<line {L(sw*0.5)} x1="512" y1="512" x2="{big[k][0]:.1f}" y2="{big[k][1]:.1f}"/>'
    return s


def g_stalker(sw):
    """ScreenBender: el punto de REC dentro del visor de la pantalla."""
    s = f'<circle fill="#fff" cx="512" cy="512" r="150"/>'
    s += f'<circle {L(sw*0.6)} cx="512" cy="512" r="206"/>'
    a, b, t = 236, 788, 92
    for (x, y, dx, dy) in ((a, a, 1, 1), (b, a, -1, 1), (a, b, 1, -1), (b, b, -1, -1)):
        s += f'<polyline {L(sw)} points="{x},{y+dy*t} {x},{y} {x+dx*t},{y}"/>'
    return s


def bend_path(t):
    """la curva del Bender: horizontal, se dobla y sube"""
    pts = []
    # tramo recto 236..520 en y=700, luego un cuarto de círculo de radio 270 hasta x=790, luego sube a 300
    R = 250
    seg1, arc, seg2 = 380, math.pi / 2 * R, 200
    total = seg1 + arc + seg2
    d = t * total
    if d <= seg1:
        return (190 + d, 730, 0)
    d -= seg1
    if d <= arc:
        a = d / R
        return (570 + R * math.sin(a), 730 - R + R * math.cos(a), a)
    d -= arc
    return (570 + R, 730 - R - d, math.pi / 2)


def g_soundbender(sw):
    """SoundBender: una onda que viaja recta y se dobla. Tres armónicos, como el espectro."""
    s = ''
    for k, (amp, freq, w) in enumerate(((130, 7, 1.0), (0, 1, 0.35))):
        pts = []
        n = 260
        for i in range(n + 1):
            t = i / n
            x, y, a = bend_path(t)
            env = math.sin(math.pi * t / 0.5) ** 0.8 if t < 0.5 else 0
            o = amp * env * math.sin(t * freq * 2 * math.pi)
            # normal a la curva: (-sin a, -cos a) en este sistema
            nx, ny = -math.sin(a) * 0 + (0 if a == 0 else 0), 0
            nx, ny = -(1 - math.sin(a)) * 0 - math.sin(a), -math.cos(a)
            pts.append((x + nx * o, y + ny * o))
        s += f'<polyline {L(sw*w)} points="{P(pts)}" opacity="{1 - k*0.2:.2f}"/>'
    s += f'<circle fill="#fff" cx="190" cy="730" r="{sw*0.9:.1f}"/>'
    return s


def g_fractos(sw):
    d = re.search(r'\sd="([^"]+)"', open(FRACTO).read()).group(1)
    k = 600 / 445
    return f'<path fill="#fff" fill-rule="evenodd" transform="translate({512-255.5*k:.1f} {512-262*k:.1f}) scale({k:.4f})" d="{d}"/>'


def g_clipper(sw):
    s = ''
    t = math.tan(math.radians(14))
    for y, x0, x1 in ((318, 232, 792), (467, 282, 792), (616, 232, 722)):
        xc = 512 + (y + 45 - 512) * t
        s += f'<rect {L(sw)} x="{x0}" y="{y}" width="{xc-34-x0:.1f}" height="90" rx="45"/>'
        s += f'<rect {L(sw)} x="{xc+34:.1f}" y="{y}" width="{x1-xc-34:.1f}" height="90" rx="45"/>'
    a, b = 512 + (236 - 512) * t, 512 + (790 - 512) * t
    s += f'<line {L(sw*0.5, DASH2)} x1="{a:.1f}" y1="236" x2="{b:.1f}" y2="790"/>'
    return s


def g_curado(sw):
    """BeatBender: la C de curado como un disco, en pixeles de grano."""
    s = dither_disc(512, 512, 120, 286, 20, 210, gap_from=322, gap_to=398)
    s += dither_disc(512, 512, 120, 286, 20, 210, gap_from=-1, gap_to=-1) if False else ''
    s += f'<path {L(sw)} d="M{512+300*math.cos(math.radians(-35)):.1f} {512+300*math.sin(math.radians(-35)):.1f} A300 300 0 1 0 {512+300*math.cos(math.radians(35)):.1f} {512+300*math.sin(math.radians(35)):.1f}"/>'
    s += f'<circle {L(sw*0.8)} cx="512" cy="512" r="96"/><circle fill="#fff" cx="512" cy="512" r="{sw*0.7:.1f}"/>'
    return s


def g_neuf(sw):
    """FilmBender: una N hecha de una sola tira de película, con su barra de control debajo."""
    N = "M318 760 L318 270 L706 754 L706 264"
    W = 112
    s = f'<path d="{N}" fill="none" stroke="#fff" stroke-width="{W}" stroke-linejoin="bevel"/>'
    s += f'<path d="{N}" fill="none" stroke="#000" stroke-width="{W-2*sw}" stroke-linejoin="bevel"/>'
    s += f'<path d="{N}" fill="none" stroke="#fff" stroke-width="{W-2*sw-22}" stroke-dasharray="12 26" stroke-linejoin="bevel"/>'
    s += f'<path d="{N}" fill="none" stroke="#000" stroke-width="{W-2*sw-52}" stroke-linejoin="bevel"/>'
    # barra de control: línea de tiempo con su cabezal
    s += f'<line {L(sw*0.5)} x1="262" y1="872" x2="762" y2="872"/>'
    s += f'<circle {L(sw*0.7)} cx="560" cy="872" r="20"/>'
    return s


def g_kyu(sw):
    """LightBender: 九 en neón dentro de un objetivo: anillo de enfoque con su escala y el diafragma detrás."""
    s = f'<circle {L(sw)} cx="512" cy="512" r="300"/>'
    s += f'<circle {L(sw*0.5)} cx="512" cy="512" r="250"/>'
    for i in range(-9, 10):
        a = math.radians(-90 + i * 7.5)
        r1, r2 = 262, (292 if i % 3 == 0 else 280)
        s += (f'<line {L(sw*0.35)} x1="{512+r1*math.cos(a):.1f}" y1="{512+r1*math.sin(a):.1f}" '
              f'x2="{512+r2*math.cos(a):.1f}" y2="{512+r2*math.sin(a):.1f}"/>')
    hexp = [(512 + 210 * math.cos(math.radians(60 * k + 30)), 512 + 210 * math.sin(math.radians(60 * k + 30))) for k in range(6)]
    s += f'<polygon {L(sw*0.35)} points="{P(hexp)}" opacity="0.55"/>'
    s += f'<circle fill="#fff" cx="512" cy="{512-300}" r="{sw*0.9:.1f}"/>'
    s += text_paths.path("zen-kaku-gothic-new-light", "九", 300, 512, 620, "#fff", "middle")
    return s


def g_jiu(sw):
    """PrintBender: la marca de registro de la imprenta y la segunda tinta corrida fuera de registro, con la trama
    de puntos que crece hasta la tinta llena."""
    s = f'<circle {L(sw)} cx="480" cy="480" r="250"/>'
    s += f'<circle fill="#fff" cx="480" cy="480" r="72"/>'
    for x1, y1, x2, y2 in ((480, 160, 480, 800), (160, 480, 800, 480)):
        s += f'<line {L(sw*0.6)} x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}"/>'
    # la segunda tinta: el mismo círculo corrido abajo a la derecha, punteado
    s += f'<circle {L(sw*0.45, DASH2)} cx="574" cy="574" r="250"/>'
    for k, r in enumerate((5, 9, 13, 17, 21)):
        s += f'<circle fill="#fff" cx="{236 + k * 50}" cy="{870}" r="{r}"/>'
    return s


# clave, nombre nueve (original, minúsculas), nombre Bender, acento del ícono, glifo
APPS = [
    ("nuun", "nüün", "MediaBender", "#FFBB5C", g_nuun),
    ("nove", "nove", "DataBender", "#3D9BFF", g_nove),
    ("stalker", "devyat", "ScreenBender", "#FF4A4A", g_stalker),
    ("soundbender", "neun", "SoundBender", "#B8F04A", g_soundbender),
    ("fractos", "fractos", "CityBender", "#A47BFF", g_fractos),
    ("clipper", "clipper", "TimeBender", "#2FE0C0", g_clipper),
    ("curado", "curado", "BeatBender", "#FF6F9A", g_curado),
    ("neuf", "neuf", "FilmBender", "#E9E2D0", g_neuf),
    ("kyu", "kyū", "LightBender", "#FF7A3D", g_kyu),
    ("jiu", "jiu", "PrintBender", "#5A6CFF", g_jiu),
]
# las marcas de la casa y de la línea
MASTERS = [
    ("nu9ve", "nu9ve", "nu9ve", "#F4F1EA", g_nu9ve),
    ("benders", "benders", "Benders", "#7FD8FF", g_bender),
]
SPECTRUM = [a[3] for a in APPS]


def mask(p, G, sc):
    return (f'<mask id="{p}" maskUnits="userSpaceOnUse" x="-200" y="-200" width="1424" height="1424">'
            f'<rect x="-200" y="-200" width="1424" height="1424" fill="#000"/>'
            f'<g transform="translate(512 512) scale({sc}) translate(-512 -512)">{G}</g></mask>')


FULL = '<rect x="-200" y="-200" width="1424" height="1424" '


def icon(key, accent, glyph, variant="full", spectrum=False):
    p = key
    if variant in ("template", "mark"):
        # monocromo: negro sobre transparente, el sistema o la app lo tiñen. La plantilla de la barra de menús
        # engruesa el trazo; la marca usa el del ícono, el mismo peso que el cristal de Fractos, para que todas
        # se vean igual de finas y con detalle junto al nombre.
        sw = 46 if variant == "template" else 26
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024"><defs>'
                f'{mask(p+"-t", glyph(sw), 1.2)}</defs>{FULL}fill="#000" mask="url(#{p}-t)"/></svg>')

    tile_top = mix(accent, '#000000', 0.70)
    tile_bot = mix(accent, '#000000', 0.90)
    ink = mix(accent, '#ffffff', 0.72)

    if variant == "favicon":
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024"><defs>'
                f'{mask(p+"-f", glyph(56), 1.14)}'
                f'<linearGradient id="{p}-fb" x1="0" y1="0" x2="0" y2="1024" gradientUnits="userSpaceOnUse">'
                f'<stop offset="0" stop-color="{tile_top}"/><stop offset="1" stop-color="{tile_bot}"/></linearGradient>'
                f'<filter id="{p}-fg" x="-200" y="-200" width="1424" height="1424" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="22"/></filter></defs>'
                f'<rect width="1024" height="1024" rx="230" fill="url(#{p}-fb)"/>'
                f'<g filter="url(#{p}-fg)" opacity="0.9">{FULL}fill="{accent}" mask="url(#{p}-f)"/></g>'
                f'{FULL}fill="{ink}" mask="url(#{p}-f)"/></svg>')

    G = glyph(26)
    grain = ''.join(f'<rect x="{x*6}" y="{y*6}" width="3" height="3" fill="{accent}" opacity="{(BAYER4[y][x]+1)/16:.3f}"/>'
                    for y in range(4) for x in range(4))
    dots = ''.join(f'<circle cx="{212+200*i}" cy="{212+200*j}" r="4.5" fill="#fff" opacity="0.14"/>'
                   for i in range(4) for j in range(4))
    if spectrum:
        wedges = ''
        for i, col in enumerate(SPECTRUM):
            a0, a1 = math.radians(-90 + 40 * i), math.radians(-90 + 40 * (i + 1))
            r = 380
            wedges += (f'<path d="M512 520 L{512+r*math.cos(a0):.1f} {520+r*math.sin(a0):.1f} '
                       f'A{r} {r} 0 0 1 {512+r*math.cos(a1):.1f} {520+r*math.sin(a1):.1f} Z" fill="{col}"/>')
        glow_layer = f'<g filter="url(#{p}-huge)" opacity="0.30">{wedges}</g>'
        halo = ''.join(f'<g filter="url(#{p}-blur)" opacity="0.35" transform="translate({18*math.cos(math.radians(40*i)):.1f} {18*math.sin(math.radians(40*i)):.1f})">{FULL}fill="{col}" mask="url(#{p}-m)"/></g>'
                       for i, col in enumerate(SPECTRUM))
    else:
        glow_layer = f'<rect x="100" y="100" width="824" height="824" fill="url(#{p}-glow)"/>'
        halo = f'<g filter="url(#{p}-blur)" opacity="0.95">{FULL}fill="{accent}" mask="url(#{p}-m)"/></g>'

    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs>
  <clipPath id="{p}-tile"><rect x="100" y="100" width="824" height="824" rx="186"/></clipPath>
  <linearGradient id="{p}-base" x1="0" y1="100" x2="0" y2="924" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="{tile_top}"/><stop offset="1" stop-color="{tile_bot}"/></linearGradient>
  <radialGradient id="{p}-glow" cx="512" cy="512" r="440" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="{accent}" stop-opacity="0.30"/><stop offset="0.6" stop-color="{accent}" stop-opacity="0.08"/>
    <stop offset="1" stop-color="{accent}" stop-opacity="0"/></radialGradient>
  <radialGradient id="{p}-vig" cx="512" cy="512" r="600" gradientUnits="userSpaceOnUse">
    <stop offset="0.55" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity="0.45"/></radialGradient>
  <radialGradient id="{p}-gf" cx="512" cy="512" r="440" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#fff" stop-opacity="0.85"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>
  <mask id="{p}-gm" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><rect width="1024" height="1024" fill="url(#{p}-gf)"/></mask>
  <pattern id="{p}-grain" width="24" height="24" patternUnits="userSpaceOnUse">{grain}</pattern>
  <linearGradient id="{p}-rim" x1="0" y1="100" x2="0" y2="924" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#fff" stop-opacity="0.38"/><stop offset="0.3" stop-color="#fff" stop-opacity="0.05"/>
    <stop offset="0.85" stop-color="#fff" stop-opacity="0.02"/><stop offset="1" stop-color="{accent}" stop-opacity="0.30"/></linearGradient>
  <radialGradient id="{p}-sheen" cx="512" cy="60" r="560" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#fff" stop-opacity="0.12"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>
  {mask(p+"-m", G, 0.84)}
  <filter id="{p}-blur" x="-200" y="-200" width="1424" height="1424" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="24"/></filter>
  <filter id="{p}-tight" x="-200" y="-200" width="1424" height="1424" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="7"/></filter>
  <filter id="{p}-huge" x="-200" y="-200" width="1424" height="1424" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="80"/></filter>
  <filter id="{p}-drop" x="-200" y="-200" width="1424" height="1424" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="18"/></filter>
</defs>
<rect x="100" y="118" width="824" height="824" rx="186" fill="#000" opacity="0.4" filter="url(#{p}-drop)"/>
<g clip-path="url(#{p}-tile)">
  <rect x="100" y="100" width="824" height="824" fill="url(#{p}-base)"/>
  {glow_layer}
  <rect x="100" y="100" width="824" height="824" fill="url(#{p}-grain)" mask="url(#{p}-gm)" opacity="0.22"/>
  {dots}
  <rect x="100" y="100" width="824" height="824" fill="url(#{p}-vig)"/>
  <rect x="100" y="100" width="824" height="824" fill="url(#{p}-sheen)"/>
  {halo}
  <g filter="url(#{p}-tight)" opacity="0.9">{FULL}fill="{accent}" mask="url(#{p}-m)"/></g>
  {FULL}fill="{ink}" mask="url(#{p}-m)"/>
</g>
<rect x="101.5" y="101.5" width="821" height="821" rx="184.5" fill="none" stroke="url(#{p}-rim)" stroke-width="3"/>
</svg>'''
