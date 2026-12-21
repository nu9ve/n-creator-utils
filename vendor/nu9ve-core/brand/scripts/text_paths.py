"""Texto como trazados (nu9ve-icon-v1 §7): los íconos no dependen de ninguna fuente instalada.

Las fuentes de brand/fonts.json se bajan una vez a la caché del usuario (~/Library/Caches/nu9ve/brand-fonts en
macOS, %LOCALAPPDATA%/nu9ve/brand-fonts en Windows, ~/.cache/nu9ve/brand-fonts en Linux, o NU9VE_BRAND_FONTS),
nunca dentro del core ni de su copia fijada en una app; se comprueban por sha256 y se dibujan con fontTools:
avance de cada glifo más el espaciado que se pida, sin kerning ni shaping (alcanza para los textos cortos de los
íconos).
"""
import hashlib
import json
import os
import sys
import urllib.request

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

BRAND = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))


def _cache():
    """La caché del usuario para las fuentes: ~/Library/Caches en macOS, %LOCALAPPDATA% en Windows y
    $XDG_CACHE_HOME (o ~/.cache) en Linux. NU9VE_BRAND_FONTS manda sobre las tres."""
    if os.environ.get("NU9VE_BRAND_FONTS"):
        return os.environ["NU9VE_BRAND_FONTS"]
    if sys.platform == "darwin":
        return os.path.expanduser("~/Library/Caches/nu9ve/brand-fonts")
    if os.name == "nt":
        base = os.environ.get("LOCALAPPDATA") or os.path.expanduser(r"~\AppData\Local")
        return os.path.join(base, "nu9ve", "brand-fonts")
    return os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "nu9ve", "brand-fonts")


CACHE = _cache()
with open(os.path.join(BRAND, "fonts.json"), encoding="utf-8") as f:
    MANIFEST = json.load(f)

_fonts = {}


def _file(key):
    spec = MANIFEST["fonts"][key]
    path = os.path.join(CACHE, os.path.basename(spec["path"]))
    if not os.path.exists(path):
        os.makedirs(CACHE, exist_ok=True)
        url = MANIFEST["source"] + spec["path"].replace("[", "%5B").replace("]", "%5D")
        with urllib.request.urlopen(url) as response:  # noqa: S310 (URL fija en fonts.json)
            data = response.read()
        with open(path + ".part", "wb") as out:
            out.write(data)
        os.replace(path + ".part", path)
    digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
    if digest != spec["sha256"]:
        os.remove(path)
        raise SystemExit(f"text_paths: {key} no coincide con su sha256 en fonts.json; se borró, vuelve a correr")
    return path


def _font(key, axes):
    cache_key = (key, tuple(sorted((axes or {}).items())))
    if cache_key not in _fonts:
        font = TTFont(_file(key))
        if "fvar" in font:
            defaults = {a.axisTag: a.defaultValue for a in font["fvar"].axes}
            defaults.update(axes or {})
            font = instancer.instantiateVariableFont(font, defaults)
        _fonts[cache_key] = font
    return _fonts[cache_key]


def width(key, text, size, spacing=0, axes=None):
    font = _font(key, axes)
    scale = size / font["head"].unitsPerEm
    cmap, hmtx = font.getBestCmap(), font["hmtx"]
    advances = [hmtx[cmap.get(ord(c), ".notdef")][0] * scale for c in text]
    return sum(advances) + spacing * (len(text) - 1)


def path_d(key, text, size, x, y, anchor="start", spacing=0, axes=None):
    """El `d` de un <path> con `text` escrito desde la línea base en `y`. `anchor`: start, middle o end."""
    font = _font(key, axes)
    scale = size / font["head"].unitsPerEm
    cmap, hmtx, glyphs = font.getBestCmap(), font["hmtx"], font.getGlyphSet()
    total = width(key, text, size, spacing, axes)
    cx = {"start": x, "middle": x - total / 2, "end": x - total}[anchor]
    pen = SVGPathPen(glyphs)
    for c in text:
        name = cmap.get(ord(c), ".notdef")
        glyphs[name].draw(TransformPen(pen, (scale, 0, 0, -scale, cx, y)))
        cx += hmtx[name][0] * scale + spacing
    return pen.getCommands()


def path(key, text, size, x, y, fill, anchor="start", spacing=0, axes=None, extra=""):
    """Un <path> listo para el SVG."""
    return f'<path d="{path_d(key, text, size, x, y, anchor, spacing, axes)}" fill="{fill}" {extra}/>'
