#!/usr/bin/env python3
"""Escribe brand/web/<marca>/: los logos de Fractos y de nu9ve para una página web, desde brand/sources/.

    python3 -I brand/scripts/make-web.py           escribe
    python3 -I brand/scripts/make-web.py --check   falla si lo escrito no es lo que da

Cada marca tiene dos, los dos SVG en texto para ponerlos en línea (en HTML, en un include_str! de Rust):

    mark.svg   el ícono: el cristal de Fractos, el 9 del MNIST de nu9ve
    logo.svg   el logotipo, con el nombre escrito: «fractos» con su cristal, «nu9ve.xyz» en su letra gótica

Todos toman el color del texto (currentColor). Los de nu9ve son PNG en su origen: van dentro del SVG como imagen
data: y una máscara de luminancia los tiñe (lo blanco se pinta, lo negro o transparente no), así que la página que
los usa admite `img-src data:` en su CSP. Necesita Pillow para achicar el 9. Determinista: los mismos bytes.
"""
import base64
import io
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
BRAND = os.path.normpath(os.path.join(HERE, ".."))
SOURCES = os.path.join(BRAND, "sources")
WEB = os.path.join(BRAND, "web")


def vector(name):
    """Un SVG de una sola tinta blanca: del color del texto y sin tamaño fijo (lo mide el CSS)."""
    svg = open(os.path.join(SOURCES, name), encoding="utf-8").read().strip()
    svg = re.sub(r'^<svg width="[\d.]+" height="[\d.]+" ', "<svg ", svg)
    return svg.replace('fill="white"', 'fill="currentColor"')


def raster(name, key, size=None):
    """Un PNG claro sobre oscuro o transparente, como máscara de luminancia sobre currentColor."""
    from PIL import Image
    image = Image.open(os.path.join(SOURCES, name))
    if size:
        image = image.resize(size, Image.Resampling.LANCZOS)
    data = io.BytesIO()
    image.save(data, "PNG", optimize=True)
    w, h = image.size
    href = "data:image/png;base64," + base64.b64encode(data.getvalue()).decode()
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}"><defs><mask id="{key}" maskUnits="userSpaceOnUse" '
            f'x="0" y="0" width="{w}" height="{h}"><image href="{href}" width="{w}" height="{h}"/></mask></defs>'
            f'<rect width="{w}" height="{h}" fill="currentColor" mask="url(#{key})"/></svg>')


def outputs():
    return {
        "fractos/mark.svg": vector("fracto.svg"),
        "fractos/logo.svg": vector("fractos-logo.svg"),
        "nu9ve/mark.svg": raster("n9v.png", "nu9ve-mark", (160, 160)),
        "nu9ve/logo.svg": raster("nu9vexyz.png", "nu9ve-logo"),
    }


def main(check):
    stale = []
    for path, svg in outputs().items():
        full = os.path.join(WEB, path)
        text = svg + "\n"
        if check:
            if not os.path.exists(full) or open(full, encoding="utf-8").read() != text:
                stale.append(path)
            continue
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as f:
            f.write(text)
    if stale:
        sys.exit(f"make-web: brand/web no está al día ({', '.join(stale)}): python3 -I brand/scripts/make-web.py")


if __name__ == "__main__":
    main("--check" in sys.argv[1:])
