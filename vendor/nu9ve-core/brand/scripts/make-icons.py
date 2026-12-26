#!/usr/bin/env python3
"""Genera los íconos de la suite (nu9ve-icon-v1) en <salida>/<app>/<variante>/.

    python3 -I brand/scripts/make-icons.py                          todas, en brand/icons/ (local, fuera de git)
    python3 -I brand/scripts/make-icons.py kyu nove                 sólo esas
    python3 -I vendor/nu9ve-core/brand/scripts/make-icons.py kyu --out build/icons
                                                                    desde la copia fijada de una app, al empaquetar

En macOS usa rsvg-convert y magick (Homebrew), iconutil (del sistema), Pillow, fontTools y las fuentes OFL de
brand/fonts.json, y escribe todo lo de nu9ve-icon-v1 §4. Fuera de macOS (Windows, Linux) rasteriza con resvg-py
(pip, con ruedas para Windows) y Pillow, sin programas externos, y escribe lo que una app de Windows usa: los PNG,
los SVG, app.ico por variante y los logos del MSIX; no el AppIcon.icns, los PDF de la marca ni las hojas de vista
previa, que son de la Mac. Ni el core ni las apps guardan lo generado: cada app fija el generador y lo
corre en su paso de empaquetado hacia una carpeta fuera de git, así que al volver a fijar el core su
siguiente build sale con los íconos al día. Desde una copia fijada no escribe nada dentro de ella (pide
--out, no deja __pycache__ y las fuentes van a la caché del usuario). Generar es determinista.
Las hojas de vista previa (brand/preview-*.png) sí se guardan: se rehacen al generar todas en brand/icons/.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zlib

DARWIN = sys.platform == "darwin"
HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # sin __pycache__: en la copia fijada de una app sería un archivo de más
sys.path.insert(0, HERE)  # con -I el directorio del script no está en sys.path



def require_modules():
    """Pillow y fontTools no vienen con Python: sin ellos, un mensaje claro en vez de una traza."""
    import importlib.util

    needed = [("PIL", "Pillow"), ("fontTools", "fontTools")] + ([] if DARWIN else [("resvg_py", "resvg-py")])
    missing = [package for module, package in needed if importlib.util.find_spec(module) is None]
    if missing:
        pip = "python3 -m pip" if DARWIN or os.name != "nt" else "py -3 -m pip"
        sys.exit(f"make-icons: falta {' y '.join(missing)} en {sys.executable}. Instálalo en ese Python "
                 f"({pip} install {' '.join(missing)}) o corre el script con el .venv de la app que lo tenga.")


require_modules()
import bender_icons as bender  # noqa: E402
import original_icons as original  # noqa: E402

BRAND = os.path.normpath(os.path.join(HERE, ".."))
ICONS = os.path.join(BRAND, "icons")
# La copia fijada de una app (vendor/nu9ve-core/brand) no se toca: ahí --out es obligatorio.
VENDORED = os.sep + os.path.join("vendor", "nu9ve-core", "brand") in BRAND
# Windows no reserva el margen que macOS deja alrededor de la loseta: sus íconos la llevan hasta el borde, sin sombra
# (nu9ve-icon-v1 §4). La loseta es 824 sobre 1024, con radio 186.
TILE, TILE_MARGIN, TILE_RADIUS = 824, 100, 186
# Hasta este lado, el Bender de Windows sale del dibujo del favicon (trazo más grueso, sin grano ni retícula).
SMALL = 48
# Los tamaños que Windows pide de la barra de tareas, Inicio y los menús, de 100 a 400 %.
TARGET_SIZES = (16, 20, 24, 30, 32, 36, 40, 44, 48, 60, 64, 72, 80, 96, 256)
# Los logos del MSIX (windows-app-v1 §9), en <clave>/bender/msix/: el lado cuadrado o (ancho, alto) de cada uno. Una
# loseta ancha lleva el ícono centrado al 60 % de su alto. Sin las variantes «unplated» Windows achica el ícono y le
# pone detrás una placa del color de acento de la persona.
MSIX_LOGOS = {
    "Square44x44Logo.png": 44,
    "Square44x44Logo.scale-200.png": 88,
    "Square44x44Logo.scale-400.png": 176,
    **{f"Square44x44Logo.targetsize-{size}{form}.png": size
       for size in TARGET_SIZES for form in ("", "_altform-unplated", "_altform-lightunplated")},
    "Square150x150Logo.png": 150,
    "Square150x150Logo.scale-200.png": 300,
    "Square150x150Logo.scale-400.png": 600,
    "StoreLogo.png": 50,
    "Wide310x150Logo.png": (310, 150),
    "Wide310x150Logo.scale-200.png": (620, 300),
    "SplashScreen.png": (620, 300),
}
ICO_SIZES = (256, 64, 48, 40, 32, 24, 20, 16)
TILE_BACKGROUND = None  # fondo de las losetas anchas, "#RRGGBB"; transparente por omisión (--tile-background)
PNG_FLAGS = ["-define", "png:exclude-chunks=date,time", "-strip"]


def run(*cmd):
    # SOURCE_DATE_EPOCH fija la fecha que cairo escribe en el PDF: regenerar sin cambios de diseño da los
    # mismos bytes, y una app que vuelve a fijar el core no ve cambios falsos (nu9ve-icon-v1 §4).
    subprocess.run(cmd, check=True, env={**os.environ, "SOURCE_DATE_EPOCH": "0"})


def svg_to_png(svg, png, size):
    if DARWIN:
        run("rsvg-convert", "-w", str(size), "-h", str(size), svg, "-o", png)
    else:
        resvg(svg, png, width=size, height=size)


def svg_to_png_height(svg, png, height):
    """A una altura dada, con el ancho que dé su proporción (la marca, recortada a su borde)."""
    if DARWIN:
        run("rsvg-convert", "-h", str(height), svg, "-o", png)
    else:
        resvg(svg, png, height=height)


def resvg(svg, png, width=None, height=None):
    """Fuera de macOS: resvg-py, que devuelve los bytes del PNG. Sin fuentes del sistema: los SVG no tienen <text>
    (§7), así que no hacen falta y el resultado no depende de la máquina."""
    import resvg_py
    with open(svg, encoding="utf-8") as f:
        text = f.read()
    data = resvg_py.svg_to_bytes(svg_string=text, width=width, height=height, skip_system_fonts=True)
    if isinstance(data, list):  # alguna versión vieja devolvía una lista de enteros
        data = bytes(data)
    with open(png, "wb") as f:
        f.write(data)


def package(folder):
    """AppIcon.icns, sólo en macOS, desde icon-1024.png."""
    if not DARWIN:
        return
    src = os.path.join(folder, "icon-1024.png")
    with tempfile.TemporaryDirectory() as tmp:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.mkdir(iconset)
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
                run("magick", src, "-resize", f"{size*scale}x{size*scale}", *PNG_FLAGS, os.path.join(iconset, name))
        run("iconutil", "-c", "icns", iconset, "-o", os.path.join(folder, "AppIcon.icns"))


def windows_icon(folder):
    """El ícono de Windows a un lado dado: la loseta de icon-1024.png recortada a su borde, sin la sombra; hasta SMALL,
    la del favicon si la variante lo tiene."""
    from PIL import Image, ImageChops, ImageDraw
    with Image.open(os.path.join(folder, "icon-1024.png")) as image:
        tile = image.convert("RGBA").crop((TILE_MARGIN, TILE_MARGIN, TILE_MARGIN + TILE, TILE_MARGIN + TILE))
    corners = Image.new("L", (TILE * 4, TILE * 4), 0)
    ImageDraw.Draw(corners).rounded_rectangle((0, 0, TILE * 4 - 1, TILE * 4 - 1), TILE_RADIUS * 4, fill=255)
    tile.putalpha(ImageChops.multiply(tile.getchannel("A"), corners.resize((TILE, TILE), Image.Resampling.LANCZOS)))
    small = tile
    favicon = os.path.join(folder, "favicon-180.png")
    if os.path.exists(favicon):
        with Image.open(favicon) as image:
            small = image.convert("RGBA")
    return lambda size: (small if size <= SMALL else tile).resize((size, size), Image.Resampling.LANCZOS)


def windows_ico(folder):
    """app.ico: cada tamaño como PNG dentro del .ico (el formato de Vista en adelante)."""
    icon = windows_icon(folder)
    images = [icon(size) for size in ICO_SIZES]
    images[0].save(os.path.join(folder, "app.ico"), sizes=[(s, s) for s in ICO_SIZES], append_images=images[1:])


def msix_logos(folder):
    """Los logos del MSIX del Bender, en <folder>/msix/: el ícono del paquete es el Bender (§6)."""
    from PIL import Image
    out = os.path.join(folder, "msix")
    os.makedirs(out, exist_ok=True)
    icon = windows_icon(folder)
    for name, size in MSIX_LOGOS.items():
        if isinstance(size, int):
            logo = icon(size)
        else:
            width, height = size
            fill = TILE_BACKGROUND or (0, 0, 0, 0)
            logo = Image.new("RGBA", (width, height), fill)
            side = int(height * 0.6)
            logo.alpha_composite(icon(side), ((width - side) // 2, (height - side) // 2))
        logo.save(os.path.join(out, name), optimize=False)


def write(folder, name, svg, sizes):
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, name + ".svg")
    with open(path, "w", encoding="utf-8") as f:
        f.write(svg + "\n")
    for size in sizes:
        svg_to_png(path, os.path.join(folder, f"{name}-{size}.png"), size)


def make_bender(key, accent, glyph):
    folder = os.path.join(ICONS, key, "bender")
    write(folder, "icon", bender.icon(key, accent, glyph, spectrum=(key == "nu9ve")), [1024])
    write(folder, "favicon", bender.icon(key, accent, glyph, "favicon"), [32, 64, 180])
    # plantilla de la barra de menús: negro sobre transparente, macOS la tiñe (18 pt, @1x y @2x)
    write(folder, "template", bender.icon(key, accent, glyph, "template"), [18, 36])
    make_mark(folder, bender.icon(key, accent, glyph, "mark"))
    package(folder)
    windows_ico(folder)
    msix_logos(folder)


def make_mark(folder, svg):
    """La marca de la barra de título (§4): el glifo solo, recortado a su borde. SVG, PDF vectorial para Xcode
    y PNG de 20 pt de alto a @1x, @2x y @3x."""
    from PIL import Image
    with tempfile.TemporaryDirectory() as tmp:
        full = os.path.join(tmp, "mark.svg")
        with open(full, "w", encoding="utf-8") as f:
            f.write(svg)
        big = os.path.join(tmp, "mark.png")
        svg_to_png(full, big, 1024)
        x0, y0, x1, y1 = Image.open(big).getchannel("A").getbbox()
    pad = 8
    x0, y0, x1, y1 = max(x0 - pad, 0), max(y0 - pad, 0), min(x1 + pad, 1024), min(y1 + pad, 1024)
    w, h = x1 - x0, y1 - y0
    svg = svg.replace('viewBox="0 0 1024 1024" width="1024" height="1024"', f'viewBox="{x0} {y0} {w} {h}" width="{w}" height="{h}"', 1)
    path = os.path.join(folder, "mark.svg")
    with open(path, "w", encoding="utf-8") as f:
        f.write(svg + "\n")
    if DARWIN:  # los PDF son para Xcode y el bordado; sin rsvg-convert no hay PDF vectorial
        write_mark_pdf(svg, path, os.path.join(folder, "mark.pdf"))
    write_stitch(svg, folder)
    for scale in (1, 2, 3):
        height = 20 * scale
        name = f"mark-20{'' if scale == 1 else f'@{scale}x'}.png"
        svg_to_png_height(path, os.path.join(folder, name), height)


STITCH_WIDTH_MM = 25    # el ancho de referencia de un bordado de pecho
STITCH_MIN_LINE_MM = 0.4  # el trazo más fino que una máquina de bordar cose limpio a ese ancho


def write_stitch(svg, folder):
    """mark-stitch.svg y .pdf, la marca para bordado (nu9ve-icon-v1 §4): una sola tinta, sin máscara ni recortes,
    con cada trazo de al menos STITCH_MIN_LINE_MM a STITCH_WIDTH_MM de ancho. Una marca que recorta con negro
    (neuf, nove) no tiene versión para bordado: se salta."""
    match = re.search(r"<mask[^>]*><rect[^>]*/>(<g transform=.*</g>)</mask>", svg, re.S)
    inner = match.group(1) if match else None
    if inner is None or "#000" in inner or "stroke-dasharray" in inner:
        return
    x0, y0, w, h = (float(v) for v in re.search(r'viewBox="([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+)"', svg).groups())
    scale = float(re.search(r"scale\(([\d.]+)\)", inner).group(1))
    floor = STITCH_MIN_LINE_MM * w / STITCH_WIDTH_MM / scale  # en unidades del glifo, antes de su escala
    def thick(m):
        return f'stroke-width="{max(float(m.group(1)), floor):.1f}"'
    body = re.sub(r'stroke-width="([\d.]+)"', thick, inner).replace("#fff", "#000")
    body = re.sub(r'\s(?:stroke-)?opacity="[\d.]+"', "", body)  # una sola tinta: sin medios tonos
    head = svg[:svg.index("<defs>")]
    stitch = head + body + "</svg>\n"
    path = os.path.join(folder, "mark-stitch.svg")
    with open(path, "w", encoding="utf-8") as f:
        f.write(stitch)
    if DARWIN:
        run("rsvg-convert", "-f", "pdf", path, "-o", os.path.join(folder, "mark-stitch.pdf"))


def write_mark_pdf(svg, path, pdf):
    """mark.pdf sin máscara: CoreGraphics dibuja vacía la máscara de luminancia que cairo escribe desde mark.svg,
    así que en macOS el PDF no se veía (2026-11-30). Una marca sin recortes sale vectorial, con sus
    trazos en negro. Una que recorta con negro dentro de la máscara (neuf, nove) no tiene equivalente sin
    máscara ni resta de trazados: sale como imagen de alfa de 24 veces 20 pt, que macOS escala nítida."""
    match = re.search(r"<mask[^>]*><rect[^>]*/>(<g transform=.*</g>)</mask>", svg, re.S)
    inner = match.group(1) if match else None
    if inner is not None and "#000" not in inner:
        positive = svg[:svg.index("<defs>")] + inner.replace("#fff", "#000") + "</svg>\n"
        with tempfile.TemporaryDirectory() as tmp:
            flat = os.path.join(tmp, "mark.svg")
            with open(flat, "w", encoding="utf-8") as f:
                f.write(positive)
            run("rsvg-convert", "-f", "pdf", flat, "-o", pdf)
        return
    from PIL import Image
    width, height = (float(v) for v in re.search(r'width="([\d.]+)" height="([\d.]+)"', svg).groups())
    with tempfile.TemporaryDirectory() as tmp:
        png = os.path.join(tmp, "mark.png")
        run("rsvg-convert", "-h", "480", path, "-o", png)
        alpha = Image.open(png).convert("RGBA").getchannel("A")
    write_alpha_pdf(alpha, width, height, pdf)


def write_alpha_pdf(alpha, width, height, pdf):
    """Un PDF de una página con una imagen negra y `alpha` como su SMask. Escrito a mano: sin fechas ni ids,
    los mismos bytes cada vez."""
    w, h = alpha.size
    black = zlib.compress(bytes(w * h), 9)
    mask = zlib.compress(alpha.tobytes(), 9)
    content = f"q {width:g} 0 0 {height:g} 0 0 cm /Im0 Do Q".encode()
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {width:g} {height:g}] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 6 0 R >>".encode(),
        f"<< /Type /XObject /Subtype /Image /Width {w} /Height {h} /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /SMask 5 0 R /Length {len(black)} >>\nstream\n".encode() + black + b"\nendstream",
        f"<< /Type /XObject /Subtype /Image /Width {w} /Height {h} /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /Length {len(mask)} >>\nstream\n".encode() + mask + b"\nendstream",
        f"<< /Length {len(content)} >>\nstream\n".encode() + content + b"\nendstream",
    ]
    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    with open(pdf, "wb") as f:
        f.write(out)


def make_original(key, draw):
    folder = os.path.join(ICONS, key, "original")
    write(folder, "icon", draw(), [1024])
    package(folder)
    windows_ico(folder)


def sheet(variant, keys, out):
    files = [os.path.join(ICONS, k, variant, "icon-1024.png") for k in keys]
    files = [f for f in files if os.path.exists(f)]
    run("magick", "montage", *files, "-tile", f"{min(len(files), 6)}x", "-geometry", "128x128+4+4",
        "-background", "#1b1b20", "-colors", "256", *PNG_FLAGS, out)


def main(only, out, tile_background=None):
    global ICONS, TILE_BACKGROUND
    TILE_BACKGROUND = tile_background
    if VENDORED and os.path.normcase(os.path.abspath(out)).startswith(os.path.normcase(BRAND)):
        sys.exit("make-icons: desde la copia fijada de una app, --out va fuera de vendor/nu9ve-core (p. ej. build/icons)")
    ICONS = os.path.abspath(out)
    entries = bender.APPS + bender.MASTERS
    drawers = dict(original.ORIGINALS)
    wanted = set(only) or {e[0] for e in entries}
    unknown = wanted - {e[0] for e in entries}
    if unknown:
        sys.exit(f"make-icons: no hay app {', '.join(sorted(unknown))}")
    # Fuera de macOS no hace falta ningún programa: resvg-py y Pillow (require_modules) lo hacen todo.
    for tool in ("rsvg-convert", "magick", "iconutil") if DARWIN else ():
        if shutil.which(tool) is None:
            sys.exit(f"make-icons: falta {tool} (rsvg-convert y magick con Homebrew; iconutil viene con macOS)")
    for key, _name, _bender_name, accent, glyph in entries:
        if key not in wanted:
            continue
        make_bender(key, accent, glyph)
        if key in drawers:
            make_original(key, drawers[key])
        print(f"{key}: listo")
    if ICONS == os.path.join(BRAND, "icons") and not only and not DARWIN:
        print("make-icons: las hojas de vista previa (brand/preview-*.png) se rehacen en la Mac, con rsvg-convert y magick")
    elif ICONS == os.path.join(BRAND, "icons") and not only:
        keys = [e[0] for e in entries]
        sheet("bender", keys, os.path.join(BRAND, "preview-bender.png"))
        sheet("original", keys, os.path.join(BRAND, "preview-original.png"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Genera los íconos de nu9ve-icon-v1.")
    parser.add_argument("apps", nargs="*", help="claves de las apps; ninguna = todas")
    parser.add_argument("--out", default=ICONS, help="carpeta de salida (por omisión brand/icons, fuera de git; obligatoria desde una copia fijada)")
    parser.add_argument("--tile-background", default=None, metavar="#RRGGBB",
                        help="fondo de las losetas anchas y la pantalla de inicio del MSIX (transparente por omisión)")
    args = parser.parse_args()
    if args.tile_background is not None and not re.fullmatch(r"#[0-9A-Fa-f]{6}", args.tile_background):
        sys.exit("make-icons: --tile-background espera un color #RRGGBB")
    main(args.apps, args.out, args.tile_background)
