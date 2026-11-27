#!/usr/bin/env python3
"""Generate clean studio showcase and web-optimized PNG assets for README."""

from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ASSETS_DIR = ROOT / "docs" / "assets"


def load_font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = (
        [
            "/System/Library/Fonts/SFNS.ttf",
            "/System/Library/Fonts/HelveticaNeue.ttc",
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
        ]
        if bold
        else [
            "/System/Library/Fonts/SFNS.ttf",
            "/System/Library/Fonts/HelveticaNeue.ttc",
            "/System/Library/Fonts/Supplemental/Arial.ttf",
        ]
    )
    for p in candidates:
        if Path(p).exists():
            try:
                return ImageFont.truetype(p, size)
            except OSError:
                pass
    return ImageFont.load_default()


def trim_alpha(im: Image.Image, pad: int = 8) -> Image.Image:
    bbox = im.getbbox()
    if not bbox:
        return im
    x0, y0, x1, y1 = bbox
    x0 = max(0, x0 - pad)
    y0 = max(0, y0 - pad)
    x1 = min(im.width, x1 + pad)
    y1 = min(im.height, y1 + pad)
    return im.crop((x0, y0, x1, y1))


def make_hero_showcase() -> None:
    W, H = 1680, 820
    canvas = Image.new("RGBA", (W, H), (18, 20, 26, 255))
    draw = ImageDraw.Draw(canvas)

    # Subtle radial-like vignette + top header glow
    for y in range(H):
        t = y / H
        r = int(20 + 10 * (1 - abs(t - 0.35)))
        g = int(23 + 11 * (1 - abs(t - 0.35)))
        b = int(30 + 14 * (1 - abs(t - 0.35)))
        draw.line([(0, y), (W, y)], fill=(r, g, b, 255))

    # Subtle rounded frame border
    draw.rounded_rectangle([12, 12, W - 13, H - 13], radius=24, outline=(255, 255, 255, 24), width=2)

    items = [
        ("/tmp/realcalc_verify_ti84p.png", "TI-84 Plus", "96×64 Monochrome · Wabbitemu"),
        ("/tmp/realcalc_verify_ti84pse.png", "TI-84 Plus SE", "Silver Edition · Wabbitemu"),
        ("/tmp/realcalc_verify_ti84pcse.png", "TI-84 Plus C SE", "320×240 Color · Wabbitemu"),
        ("/tmp/realcalc_verify_nspire_hd.png", "TI-Nspire CX CAS", "320×240 CAS · Firebird ARM64 JIT"),
    ]

    title_font = load_font(22, bold=True)
    sub_font = load_font(15, bold=False)

    col_w = (W - 120) // 4
    target_h = 620
    top_y = 48

    for idx, (src_path, title, sub) in enumerate(items):
        im = Image.open(src_path).convert("RGBA")
        # Crop slightly generous shadow so calculators sit evenly
        im = trim_alpha(im, pad=12)
        scale = target_h / im.height
        nw = int(round(im.width * scale))
        nh = int(round(im.height * scale))
        resized = im.resize((nw, nh), Image.Resampling.LANCZOS)

        cx = 60 + col_w * idx + col_w // 2
        px = cx - nw // 2
        py = top_y + (target_h - nh) // 2
        canvas.alpha_composite(resized, (px, py))

        draw.text((cx, top_y + target_h + 36), title, fill=(242, 245, 250, 255), font=title_font, anchor="mm")
        draw.text((cx, top_y + target_h + 64), sub, fill=(148, 163, 184, 255), font=sub_font, anchor="mm")

    canvas.convert("RGB").save(ASSETS_DIR / "hero-showcase.png", "PNG", optimize=True)


def make_single_previews() -> None:
    # Copy Logo
    logo = Image.open(ROOT / "resources" / "icon" / "out" / "png" / "AppIcon-512.png").convert("RGBA")
    logo.save(ASSETS_DIR / "logo.png", "PNG", optimize=True)

    # Picker screenshot
    picker = trim_alpha(Image.open("/tmp/realcalc_verify_picker_hd.png").convert("RGBA"), pad=16)
    picker.save(ASSETS_DIR / "picker.png", "PNG", optimize=True)

    # Nspire HD preview (scaled cleanly to 1080px tall for crisp README display)
    nsp = trim_alpha(Image.open("/tmp/realcalc_verify_nspire_hd.png").convert("RGBA"), pad=16)
    if nsp.height > 1100:
        s = 1100 / nsp.height
        nsp = nsp.resize((int(round(nsp.width * s)), 1100), Image.Resampling.LANCZOS)
    nsp.save(ASSETS_DIR / "nspire-hd.png", "PNG", optimize=True)

    # TI-84 Plus C SE preview
    cse = trim_alpha(Image.open("/tmp/realcalc_verify_ti84pcse.png").convert("RGBA"), pad=16)
    if cse.height > 1100:
        s = 1100 / cse.height
        cse = cse.resize((int(round(cse.width * s)), 1100), Image.Resampling.LANCZOS)
    cse.save(ASSETS_DIR / "ti84pcse.png", "PNG", optimize=True)


def main() -> None:
    ASSETS_DIR.mkdir(parents=True, exist_ok=True)
    make_hero_showcase()
    make_single_previews()
    for f in sorted(ASSETS_DIR.glob("*.png")):
        im = Image.open(f)
        print(f"Generated {f.name}: {im.size[0]}x{im.size[1]} {im.mode} ({f.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
