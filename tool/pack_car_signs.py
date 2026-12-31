"""Packs the filmed hazard scenes (see render_car_signs_test.dart) into the Android app.

Needs Pillow. As WebP they take about a tenth of the room they need as PNG.
A list in the car can't move, so the one still moment of each goes along too:
unpacking a dozen films to show twelve pictures would keep the driver waiting.
"""
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parent.parent
out = root / "android/app/src/main/assets/car/signs"
out.mkdir(parents=True, exist_ok=True)
stills = root / "android/app/src/main/assets/car/stills"
stills.mkdir(parents=True, exist_ok=True)

# As HazardScenes.kt: six frames across, and the eighth is the still one.
ACROSS, STILL = 6, 7
films = sorted((root / "build/car-signs").glob("*.png"))
for film in films:
    sheet = Image.open(film)
    sheet.save(out / f"{film.stem}.webp", quality=82, method=6)
    size = sheet.width // ACROSS
    left, top = STILL % ACROSS * size, STILL // ACROSS * size
    sheet.crop((left, top, left + size, top + size)).save(stills / f"{film.stem}.webp", quality=88, method=6)
for name, folder in (("films", out), ("stills", stills)):
    total = sum(f.stat().st_size for f in folder.glob("*.webp"))
    print(f"{len(films)} {name}, {total / 1024:.0f} KB")
