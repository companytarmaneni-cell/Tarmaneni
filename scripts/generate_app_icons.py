#!/usr/bin/env python3
"""Generate platform launcher icons from the approved 2048px brand artwork."""
from __future__ import annotations

import json
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
SOURCE = APP / "assets/brand/store_tarmanini_icon_source_2048.png"
BASE = APP / "assets/brand/store_tarmanini_icon.png"


def export(size: int, path: Path) -> None:
    with Image.open(SOURCE) as original:
        image = original.convert("RGB").resize(
            (size, size), Image.Resampling.LANCZOS
        )
        path.parent.mkdir(parents=True, exist_ok=True)
        image.save(path, format="PNG", optimize=True)


# Keep a clean 1024px master copy used as the scalable in-project icon.
export(1024, BASE)

# Android legacy launcher densities.
for density, size in {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}.items():
    export(size, APP / f"android/app/src/main/res/mipmap-{density}/ic_launcher.png")

# iOS sizes follow the existing Xcode asset catalog manifest.
icon_dir = APP / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
contents = json.loads((icon_dir / "Contents.json").read_text(encoding="utf-8"))
for item in contents["images"]:
    filename = item.get("filename")
    if not filename:
        continue
    pixels = round(float(item["size"].split("x")[0]) * float(item["scale"][0]))
    export(pixels, icon_dir / filename)

# Progressive Web App icons. The artwork leaves sufficient central safe area
# for launchers that crop maskable icons to a circle, squircle, or rounded rect.
web_icons = APP / "web/icons"
for name, size in {
    "Icon-192.png": 192,
    "Icon-512.png": 512,
    "Icon-maskable-192.png": 192,
    "Icon-maskable-512.png": 512,
}.items():
    export(size, web_icons / name)
export(64, APP / "web/favicon.png")

print("Generated Android, iOS, and web app icons from:", SOURCE)
