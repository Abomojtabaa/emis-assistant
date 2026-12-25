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
# Install into an isolated directory and explicitly expose it to this process.
# pip's user site may not be on sys.path until the next interpreter startup.
import importlib
if "--prepared" not in sys.argv:
  with tempfile.TemporaryDirectory(prefix="emis-fonttools-") as deps:
    subprocess.check_call([sys.executable, "-m", "pip", "install",
                           "--disable-pip-version-check", "--target", deps,
                           "fonttools==4.55.3"])
    sys.path.insert(0, deps)
    importlib.invalidate_caches()
    # Keep the dependency directory alive for all lazy imports in fontTools.
    subprocess.check_call([sys.executable, __file__, "--prepared"], env={
        **__import__("os").environ,
        "PYTHONPATH": deps + __import__("os").pathsep + __import__("os").environ.get("PYTHONPATH", ""),
    })
    sys.exit(0)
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
