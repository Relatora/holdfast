"""Packs the filmed hazard scenes (see render_car_signs_test.dart) into the Android app.

Needs Pillow. As WebP they take about a tenth of the room they need as PNG.
"""
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parent.parent
out = root / "android/app/src/main/assets/car/signs"
out.mkdir(parents=True, exist_ok=True)
films = sorted((root / "build/car-signs").glob("*.png"))
for film in films:
    Image.open(film).save(out / f"{film.stem}.webp", quality=82, method=6)
size = sum(f.stat().st_size for f in out.glob("*.webp"))
print(f"{len(films)} films, {size / 1024:.0f} KB")
