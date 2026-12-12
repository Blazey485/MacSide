#!/usr/bin/env python3
"""Generate launcher icons from macos/Logo.png.

Usage (from repo root):
    python3 android/tools/generate_launcher_icon.py

Requires Pillow (`pip install pillow`). Writes legacy density icons and
adaptive-icon foregrounds under android/app/src/main/res/mipmap-*/, on the
panel "standard" background (#090d12). Adaptive foregrounds keep the logo
inside the central safe zone (62% of the 108dp canvas, transparent around
it) so circular/squircle masks do not clip it.
"""

from pathlib import Path

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
SOURCE = REPO_ROOT / "macos" / "Logo.png"
RES = REPO_ROOT / "android" / "app" / "src" / "main" / "res"
BACKGROUND = (9, 13, 18, 255)  # #090d12

# density -> (legacy px, adaptive foreground px for 108dp)
DENSITIES = {
    "mdpi": (48, 108),
    "hdpi": (72, 162),
    "xhdpi": (96, 216),
    "xxhdpi": (144, 324),
    "xxxhdpi": (192, 432),
}


def fit(logo: Image.Image, box: int) -> Image.Image:
    """Resize logo (RGBA) to fit inside a box x box square, keeping aspect."""
    fitted = logo.copy()
    fitted.thumbnail((box, box), Image.LANCZOS)
    return fitted


def centered(canvas_size: int, asset: Image.Image, background=None) -> Image.Image:
    canvas = Image.new(
        "RGBA", (canvas_size, canvas_size), background if background else (0, 0, 0, 0)
    )
    offset = ((canvas_size - asset.width) // 2, (canvas_size - asset.height) // 2)
    canvas.alpha_composite(asset, offset)
    return canvas


def main() -> None:
    logo = Image.open(SOURCE).convert("RGBA")
    for density, (legacy_px, foreground_px) in DENSITIES.items():
        out_dir = RES / f"mipmap-{density}"
        out_dir.mkdir(parents=True, exist_ok=True)

        # Legacy launcher icon: logo at 80% on the themed background.
        legacy = centered(legacy_px, fit(logo, int(legacy_px * 0.8)), BACKGROUND)
        legacy.save(out_dir / "ic_launcher.png")
        legacy.save(out_dir / "ic_launcher_round.png")

        # Adaptive foreground: logo at 62% (safe zone), transparent canvas.
        foreground = centered(foreground_px, fit(logo, int(foreground_px * 0.62)))
        foreground.save(out_dir / "ic_launcher_foreground.png")

        print(f"{density}: legacy {legacy_px}px, foreground {foreground_px}px")

    print(f"Icons generated from {SOURCE}")


if __name__ == "__main__":
    main()
