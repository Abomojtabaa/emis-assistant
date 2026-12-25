"""Prepare pinned Cairo static fonts before Flutter builds."""
from pathlib import Path
import subprocess
import sys
import urllib.request
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "assets" / "fonts"
OUT.mkdir(parents=True, exist_ok=True)
BASE = "https://raw.githubusercontent.com/google/fonts/ba5b6e57f9ba58c967fbe54dafb5eaa12fcc77c9/ofl/cairo/"
subprocess.check_call([sys.executable, "-m", "pip", "install", "--disable-pip-version-check", "fonttools==4.55.3"])
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

with tempfile.TemporaryDirectory() as temp:
    source = Path(temp) / "Cairo.ttf"
    source.write_bytes(urllib.request.urlopen(BASE + "Cairo%5Bslnt%2Cwght%5D.ttf", timeout=60).read())
    for weight in (400, 500, 600, 700, 800, 900):
        with TTFont(source) as font:
            axes = {axis.axisTag: axis.defaultValue for axis in font["fvar"].axes}
            axes["wght"] = weight
            static = instantiateVariableFont(font, axes, inplace=True)
            static.save(OUT / f"Cairo-{weight}.ttf")
    (OUT / "OFL.txt").write_bytes(urllib.request.urlopen(BASE + "OFL.txt", timeout=60).read())
print("Cairo static fonts prepared.")
