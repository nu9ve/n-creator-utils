#!/usr/bin/env python3
"""Genera los íconos de la suite (nu9ve-icon-v1) en <salida>/<app>/<variante>/.

    python3 -I brand/scripts/make-icons.py                          todas, en brand/icons/ (local, fuera de git)
    python3 -I brand/scripts/make-icons.py kyu nove                 sólo esas
    python3 -I vendor/nu9ve-core/brand/scripts/make-icons.py kyu --out build/icons
                                                                    desde la copia fijada de una app, al empaquetar

Corre en macOS: usa rsvg-convert y magick (Homebrew), iconutil (del sistema), Pillow, fontTools y las
fuentes OFL de brand/fonts.json. Ni el core ni las apps guardan lo generado: cada app fija el generador y lo
corre en su paso de empaquetado hacia una carpeta fuera de git, así que al volver a fijar el core su
siguiente build sale con los íconos al día. Desde una copia fijada no escribe nada dentro de ella (pide
--out, no deja __pycache__ y las fuentes van a la caché del usuario). Generar es determinista.
Las hojas de vista previa (brand/preview-*.png) sí se guardan: se rehacen al generar todas en brand/icons/.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # sin __pycache__: en la copia fijada de una app sería un archivo de más
sys.path.insert(0, HERE)  # con -I el directorio del script no está en sys.path

import bender_icons as bender  # noqa: E402
import original_icons as original  # noqa: E402

BRAND = os.path.normpath(os.path.join(HERE, ".."))
ICONS = os.path.join(BRAND, "icons")
# La copia fijada de una app (vendor/nu9ve-core/brand) no se toca: ahí --out es obligatorio.
VENDORED = os.sep + os.path.join("vendor", "nu9ve-core", "brand") in BRAND
PNG_FLAGS = ["-define", "png:exclude-chunks=date,time", "-strip"]


def run(*cmd):
    # SOURCE_DATE_EPOCH fija la fecha que cairo escribe en el PDF: regenerar sin cambios de diseño da los
    # mismos bytes, y una app que vuelve a fijar el core no ve cambios falsos (nu9ve-icon-v1 §4).
    subprocess.run(cmd, check=True, env={**os.environ, "SOURCE_DATE_EPOCH": "0"})


def svg_to_png(svg, png, size):
    run("rsvg-convert", "-w", str(size), "-h", str(size), svg, "-o", png)


def package(folder):
    """AppIcon.icns (macOS) y app.ico (Windows) desde icon-1024.png."""
    src = os.path.join(folder, "icon-1024.png")
    with tempfile.TemporaryDirectory() as tmp:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.mkdir(iconset)
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
                run("magick", src, "-resize", f"{size*scale}x{size*scale}", *PNG_FLAGS, os.path.join(iconset, name))
        run("iconutil", "-c", "icns", iconset, "-o", os.path.join(folder, "AppIcon.icns"))
    run("magick", src, "-define", "icon:auto-resize=256,64,48,32,24,16", os.path.join(folder, "app.ico"))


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
    run("rsvg-convert", "-f", "pdf", path, "-o", os.path.join(folder, "mark.pdf"))
    for scale in (1, 2, 3):
        height = 20 * scale
        name = f"mark-20{'' if scale == 1 else f'@{scale}x'}.png"
        run("rsvg-convert", "-h", str(height), path, "-o", os.path.join(folder, name))


def make_original(key, draw):
    folder = os.path.join(ICONS, key, "original")
    write(folder, "icon", draw(), [1024])
    package(folder)


def sheet(variant, keys, out):
    files = [os.path.join(ICONS, k, variant, "icon-1024.png") for k in keys]
    files = [f for f in files if os.path.exists(f)]
    run("magick", "montage", *files, "-tile", f"{min(len(files), 6)}x", "-geometry", "128x128+4+4",
        "-background", "#1b1b20", "-colors", "256", *PNG_FLAGS, out)


def main(only, out):
    global ICONS
    if VENDORED and os.path.abspath(out).startswith(BRAND):
        sys.exit("make-icons: desde la copia fijada de una app, --out va fuera de vendor/nu9ve-core (p. ej. build/icons)")
    ICONS = os.path.abspath(out)
    entries = bender.APPS + bender.MASTERS
    drawers = dict(original.ORIGINALS)
    wanted = set(only) or {e[0] for e in entries}
    unknown = wanted - {e[0] for e in entries}
    if unknown:
        sys.exit(f"make-icons: no hay app {', '.join(sorted(unknown))}")
    for tool in ("rsvg-convert", "magick", "iconutil"):
        if shutil.which(tool) is None:
            sys.exit(f"make-icons: falta {tool} (rsvg-convert y magick con Homebrew; iconutil viene con macOS)")
    for key, _name, _bender_name, accent, glyph in entries:
        if key not in wanted:
            continue
        make_bender(key, accent, glyph)
        if key in drawers:
            make_original(key, drawers[key])
        print(f"{key}: listo")
    if ICONS == os.path.join(BRAND, "icons") and not only:
        keys = [e[0] for e in entries]
        sheet("bender", keys, os.path.join(BRAND, "preview-bender.png"))
        sheet("original", keys, os.path.join(BRAND, "preview-original.png"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Genera los íconos de nu9ve-icon-v1.")
    parser.add_argument("apps", nargs="*", help="claves de las apps; ninguna = todas")
    parser.add_argument("--out", default=ICONS, help="carpeta de salida (por omisión brand/icons, fuera de git; obligatoria desde una copia fijada)")
    args = parser.parse_args()
    main(args.apps, args.out)
