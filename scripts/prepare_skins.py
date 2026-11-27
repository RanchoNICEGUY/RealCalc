#!/usr/bin/env python3
"""Prepare calculator skins, keymaps, Contract C JSON files, and debug overlays."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
WABBIT_TABLET_DIR = (
    ROOT / "third_party" / "wabbitemu-android" / "app" / "src" / "main" / "assets" / "tablet"
)
FIREBIRD_KEYMAP_H = ROOT / "third_party" / "firebird" / "keymap.h"
NSPIRE_SOURCE_PNG = ROOT / "build" / "nspire_ai_remaster.png"
SKINS_OUT_DIR = ROOT / "resources" / "skins"
DEBUG_OUT_DIR = ROOT / "build"

# TI-84 Wabbitemu (group, bit) -> canonical key label
TI84_KEY_LABELS: dict[tuple[int, int], str] = {
    (6, 4): "Y=",
    (6, 3): "WINDOW",
    (6, 2): "ZOOM",
    (6, 1): "TRACE",
    (6, 0): "GRAPH",
    (0, 3): "UP",
    (0, 0): "DOWN",
    (0, 1): "LEFT",
    (0, 2): "RIGHT",
    (6, 5): "2ND",
    (6, 6): "MODE",
    (6, 7): "DEL",
    (5, 7): "ALPHA",
    (4, 7): "X,T,θ,n",
    (3, 7): "STAT",
    (5, 6): "MATH",
    (4, 6): "APPS",
    (3, 6): "PRGM",
    (2, 6): "VARS",
    (1, 6): "CLEAR",
    (5, 5): "x^-1",
    (4, 5): "SIN",
    (3, 5): "COS",
    (2, 5): "TAN",
    (1, 5): "^",
    (5, 4): "x^2",
    (4, 4): ",",
    (3, 4): "(",
    (2, 4): ")",
    (1, 4): "÷",
    (5, 3): "LOG",
    (4, 3): "7",
    (3, 3): "8",
    (2, 3): "9",
    (1, 3): "×",
    (5, 2): "LN",
    (4, 2): "4",
    (3, 2): "5",
    (2, 2): "6",
    (1, 2): "-",
    (5, 1): "STO>",
    (4, 1): "1",
    (3, 1): "2",
    (2, 1): "3",
    (1, 1): "+",
    (5, 0): "ON",
    (4, 0): "0",
    (3, 0): ".",
    (2, 0): "(-)",
    (1, 0): "ENTER",
}

# Non-self-intersecting outer faceplate polygon matching SkinBitmapLoader.RECT_POINTS (700x1450)
TI84_FACEPLATE_POLY = [
    (74, 546),
    (626, 546),
    (632, 1070),
    (558, 1350),
    (524, 1364),
    (190, 1366),
    (150, 1350),
    (74, 1136),
]

TI84_SPECS = [
    {
        "id": "ti84p",
        "displayName": "TI-84 Plus",
        "skinSrc": "ti84p.png",
        "keymapSrc": "ti84psekeymap.png",
        "lcdPixelWidth": 96,
        "lcdPixelHeight": 64,
        "compositeFaceplate": False,
    },
    {
        "id": "ti84pse",
        "displayName": "TI-84 Plus SE",
        "skinSrc": "ti84pse.png",
        "keymapSrc": "ti84psekeymap.png",
        "lcdPixelWidth": 96,
        "lcdPixelHeight": 64,
        "compositeFaceplate": True,
    },
    {
        "id": "ti84pcse",
        "displayName": "TI-84 Plus C SE",
        "skinSrc": "ti84pcse.png",
        "keymapSrc": "ti84pcsekeymap.png",
        "lcdPixelWidth": 320,
        "lcdPixelHeight": 240,
        "compositeFaceplate": True,
    },
]


def parse_firebird_keymap_header(path: Path) -> tuple[int, dict[str, int]]:
    """Parse ROWS/COLS and enum symbol -> keymap_id from Firebird keymap.h."""
    text = path.read_text(encoding="utf-8")
    cols_match = re.search(r"COLS\s*=\s*(\d+)", text)
    if not cols_match:
        raise ValueError(f"Could not find COLS in {path}")
    cols = int(cols_match.group(1))

    enum_match = re.search(r"enum\s*\{(.*?)\};", text, re.DOTALL)
    if not enum_match:
        raise ValueError(f"Could not find keymap enum in {path}")

    symbols = [
        tok.strip()
        for tok in enum_match.group(1).split(",")
        if tok.strip()
    ]
    mapping = {sym: idx for idx, sym in enumerate(symbols)}
    return cols, mapping


def prepare_ti84_skin(spec: dict[str, Any]) -> dict[str, Any]:
    """Build skin PNG, 1:1 nearest-neighbor keymap PNG, and Contract C JSON for a TI-84 model."""
    skin_id = spec["id"]
    skin_im = Image.open(WABBIT_TABLET_DIR / spec["skinSrc"]).convert("RGBA")
    keymap_src_im = Image.open(WABBIT_TABLET_DIR / spec["keymapSrc"]).convert("RGBA")

    if spec["compositeFaceplate"]:
        # Composite Wabbitemu default Color.GRAY (#888888) faceplate behind translucent body
        bg = Image.new("RGBA", skin_im.size, (0, 0, 0, 0))
        ImageDraw.Draw(bg).polygon(TI84_FACEPLATE_POLY, fill=(136, 136, 136, 255))
        skin_im = Image.alpha_composite(bg, skin_im)

    # Scale keymap 1:1 with skin dimensions using NEAREST so key RGB values remain exact
    keymap_im = keymap_src_im.resize(skin_im.size, Image.Resampling.NEAREST)

    skin_out_name = f"{skin_id}.png"
    keymap_out_name = f"{skin_id}_keymap.png"
    skin_im.save(SKINS_OUT_DIR / skin_out_name, "PNG")
    keymap_im.save(SKINS_OUT_DIR / keymap_out_name, "PNG")

    w, h = keymap_im.size
    pix = keymap_im.load()
    boxes: dict[tuple[int, int, int], list[int]] = {}
    for y in range(h):
        for x in range(w):
            r, g, b, _ = pix[x, y]
            if (r, g, b) == (255, 255, 255):
                continue
            rgb = (r, g, b)
            bb = boxes.get(rgb)
            if bb is None:
                boxes[rgb] = [x, y, x, y]
            else:
                if x < bb[0]:
                    bb[0] = x
                if y < bb[1]:
                    bb[1] = y
                if x > bb[2]:
                    bb[2] = x
                if y > bb[3]:
                    bb[3] = y

    red_bb = boxes.pop((255, 0, 0), None)
    if red_bb is None:
        raise RuntimeError(f"Missing #FF0000 lcdRect in {spec['keymapSrc']}")

    lcd_rect = {
        "x": red_bb[0],
        "y": red_bb[1],
        "w": red_bb[2] - red_bb[0] + 1,
        "h": red_bb[3] - red_bb[1] + 1,
    }

    keys: list[dict[str, Any]] = []
    for (r, g, b), (x0, y0, x1, y1) in sorted(boxes.items(), key=lambda kv: (kv[1][1], kv[1][0])):
        if r != 0:
            raise RuntimeError(f"Unexpected non-zero R channel in keymap RGB {(r, g, b)}")
        group = g >> 4
        bit = b >> 4
        label = TI84_KEY_LABELS.get((group, bit))
        if label is None:
            raise RuntimeError(f"Unmapped TI-84 key (group={group}, bit={bit}) rgb={(r, g, b)}")
        keys.append(
            {
                "label": label,
                "group": group,
                "bit": bit,
                "x": x0,
                "y": y0,
                "w": x1 - x0 + 1,
                "h": y1 - y0 + 1,
                "keymapRGB": [r, g, b],
            }
        )

    data = {
        "id": skin_id,
        "displayName": spec["displayName"],
        "engine": "wabbitemu",
        "skinImage": skin_out_name,
        "keymapImage": keymap_out_name,
        "imageWidth": w,
        "imageHeight": h,
        "lcdRect": lcd_rect,
        "lcdPixelWidth": spec["lcdPixelWidth"],
        "lcdPixelHeight": spec["lcdPixelHeight"],
        "touchpadRect": None,
        "keys": keys,
    }
    (SKINS_OUT_DIR / f"{skin_id}.json").write_text(
        json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    return data


def clean_outer_fringe(im: Image.Image) -> Image.Image:
    """Remove white pre-blended fringe on low-alpha outer perimeter pixels of Nspire body."""
    out = im.copy()
    w, h = out.size
    pix = out.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = pix[x, y]
            if a == 0:
                pix[x, y] = (0, 0, 0, 0)
            elif a < 255 and (r + g + b) / 3 > 120:
                # Replace light background-contaminated edge RGB with neutral dark bezel color
                pix[x, y] = (46, 46, 48, a)
    return out


def prepare_nspire_skin() -> dict[str, Any]:
    """Build native HD PNG (from AI remaster + polish) and Contract C JSON for TI-Nspire CX CAS."""
    from collections import deque

    cols, sym_map = parse_firebird_keymap_header(FIREBIRD_KEYMAP_H)
    raw = Image.open(NSPIRE_SOURCE_PNG).convert("RGBA")
    rw, rh = raw.size  # 768 x 1376

    # 1. Darken X, Y, Z keycaps to match V/W dark alpha keycaps while keeping crisp white letters
    rpix = raw.load()
    for kx, ky, kw, kh in [(296, 1274, 46, 38), (362, 1274, 46, 38), (428, 1274, 46, 38)]:
        for py in range(ky, ky + kh):
            for px in range(kx, kx + kw):
                r, g, b, a = rpix[px, py]
                lum = (r + g + b) / 3.0
                if 50 <= lum <= 165:
                    # Map gray keycap surface (lum ~110) smoothly down to V/W charcoal (~40)
                    f = 0.36
                    rpix[px, py] = (int(r * f), int(g * f), int(b * f), a)

    # 2. Extend canvas vertically (+14px top, +12px bottom -> 768 x 1402) and shape clean rounded top corners
    pad_top = 14
    pad_bot = 12
    cw, ch = rw, rh + pad_top + pad_bot
    skin_im = Image.new("RGBA", (cw, ch), (255, 255, 255, 255))
    skin_im.paste(raw, (0, pad_top))

    # Clone top edge strip slightly upward (6px) so top bezel has crisp rounded crown
    top_strip = raw.crop((0, 0, rw, 8))
    skin_im.paste(top_strip.resize((rw, 8), Image.Resampling.BILINEAR), (0, pad_top - 6))
    y_offset = pad_top

    # Round top-left and top-right corners to white outside radius so flood-fill creates smooth top silhouette
    spix = skin_im.load()
    # Body x span is 32..736; top edge starts at y = pad_top - 6 = 8
    top_y = pad_top - 6
    body_l, body_r = 32, 736
    corner_r = 28
    for py in range(top_y, top_y + corner_r):
        for px in range(body_l, body_l + corner_r):
            dx = (body_l + corner_r) - px
            dy = (top_y + corner_r) - py
            if dx * dx + dy * dy > corner_r * corner_r:
                spix[px, py] = (255, 255, 255, 255)
        for px in range(body_r - corner_r + 1, body_r + 1):
            dx = px - (body_r - corner_r)
            dy = (top_y + corner_r) - py
            if dx * dx + dy * dy > corner_r * corner_r:
                spix[px, py] = (255, 255, 255, 255)

    # 3. Flood-fill remove white exterior background -> clean alpha=0 + anti-aliased dark bezel edge
    visited = bytearray(cw * ch)
    q = deque()
    for sx, sy in [(0, 0), (cw - 1, 0), (0, ch - 1), (cw - 1, ch - 1)]:
        visited[sy * cw + sx] = 1
        q.append((sx, sy))

    def is_outer_white(x: int, y: int) -> bool:
        r, g, b, _ = spix[x, y]
        return r > 225 and g > 225 and b > 225

    while q:
        cx, cy = q.popleft()
        spix[cx, cy] = (0, 0, 0, 0)
        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < cw and 0 <= ny < ch:
                idx = ny * cw + nx
                if not visited[idx] and is_outer_white(nx, ny):
                    visited[idx] = 1
                    q.append((nx, ny))

    # Feather/de-fringe 1px-2px perimeter touching transparent background
    for py in range(1, ch - 1):
        for px in range(1, cw - 1):
            r, g, b, a = spix[px, py]
            if a == 0:
                continue
            lum = (r + g + b) / 3.0
            has_trans_neighbor = any(
                spix[nx, ny][3] == 0
                for nx, ny in ((px - 1, py), (px + 1, py), (px, py - 1), (px, py + 1))
            )
            if has_trans_neighbor and lum > 130:
                new_a = max(0, min(255, int((245 - lum) * 2.1)))
                spix[px, py] = (64, 66, 70, new_a)

    # 4. Exact 4:3/bezel screen area (x=126, y=131+y_offset, w=516, h=376)
    lcd_rect = {
        "x": 126,
        "y": 131 + y_offset,
        "w": 516,
        "h": 376,
    }
    draw = ImageDraw.Draw(skin_im)
    draw.rectangle(
        [
            lcd_rect["x"],
            lcd_rect["y"],
            lcd_rect["x"] + lcd_rect["w"] - 1,
            lcd_rect["y"] + lcd_rect["h"] - 1,
        ],
        fill=(12, 12, 14, 255),
    )

    skin_out_name = "nspire.png"
    skin_im.save(SKINS_OUT_DIR / skin_out_name, "PNG")

    touchpad_rect = {
        "x": 244,
        "y": 546 + y_offset,
        "w": 280,
        "h": 198,
    }

    # All 70 physical keys (excluding touchpad), measured directly on 768x1376 AI remaster + y_offset
    raw_keys: list[tuple[str, str, int, int, int, int]] = [
        # Top softkeys (left & right of touchpad)
        ("esc", "esc", 98, 550, 84, 48),
        ("pad", "pad", 98, 622, 84, 48),
        ("tab", "tab", 98, 696, 84, 48),
        ("on", "on", 588, 550, 84, 48),
        ("doc", "doc", 588, 622, 84, 48),
        ("menu", "menu", 588, 696, 84, 48),
        # Modifier/function row below touchpad
        ("ctrl", "ctrl", 98, 798, 82, 46),
        ("shift", "shift", 238, 798, 84, 46),
        ("var", "var", 448, 798, 84, 46),
        ("del", "del", 588, 798, 84, 46),
        # Left dual-columns (4 rows x 2)
        ("=", "equ", 98, 870, 60, 46),
        ("trig", "trig", 162, 870, 60, 46),
        ("^", "pow", 98, 938, 60, 46),
        ("x^2", "squ", 162, 938, 60, 46),
        ("e^x", "exp", 98, 1004, 60, 46),
        ("10^x", "pow10", 162, 1004, 60, 46),
        ("(", "pleft", 98, 1072, 60, 46),
        (")", "pright", 162, 1072, 60, 46),
        # Center numpad (4 rows x 3)
        ("7", "n7", 238, 870, 84, 46),
        ("8", "n8", 342, 870, 84, 46),
        ("9", "n9", 448, 870, 84, 46),
        ("4", "n4", 238, 938, 84, 46),
        ("5", "n5", 342, 938, 84, 46),
        ("6", "n6", 448, 938, 84, 46),
        ("1", "n1", 238, 1004, 84, 46),
        ("2", "n2", 342, 1004, 84, 46),
        ("3", "n3", 448, 1004, 84, 46),
        ("0", "n0", 238, 1072, 84, 46),
        (".", "dot", 342, 1072, 84, 46),
        ("(-)", "neg", 448, 1072, 84, 46),
        # Right dual-columns (3 rows x 2) + enter
        ("templates", "metrix", 552, 870, 58, 46),
        ("catalog", "cat", 614, 870, 58, 46),
        ("×", "mult", 552, 938, 58, 46),
        ("÷", "div", 614, 938, 58, 46),
        ("+", "plus", 552, 1004, 58, 46),
        ("-", "minus", 614, 1004, 58, 46),
        ("enter", "enter", 552, 1072, 120, 46),
    ]

    # Bottom alpha keyboard (4 rows)
    alpha_cols = [
        (98, 54),   # col 0 (EE, pi, ,)
        (176, 44),  # col 1
        (236, 44),  # col 2
        (296, 44),  # col 3
        (362, 44),  # col 4
        (428, 44),  # col 5
        (492, 44),  # col 6
        (554, 44),  # col 7
        (616, 56),  # col 8 (?!, flag, ret)
    ]
    alpha_rows = [
        (1140, 36, [("EE", "ee"), ("A", "aa"), ("B", "ab"), ("C", "ac"), ("D", "ad"), ("E", "ae"), ("F", "af"), ("G", "ag"), ("?!", "punct")]),
        (1185, 36, [("π", "pi"), ("H", "ah"), ("I", "ai"), ("J", "aj"), ("K", "ak"), ("L", "al"), ("M", "am"), ("N", "an"), ("flag", "flag")]),
        (1230, 36, [(",", "comma"), ("O", "ao"), ("P", "ap"), ("Q", "aq"), ("R", "ar"), ("S", "as"), ("T", "at"), ("U", "au"), ("ret", "ret")]),
    ]
    for ry, rh, items in alpha_rows:
        for col_idx, (lbl, sym) in enumerate(items):
            cx, cw_k = alpha_cols[col_idx]
            raw_keys.append((lbl, sym, cx, ry, cw_k, rh))

    row4_y, row4_h = 1274, 36
    for col_idx, (lbl, sym) in [
        (1, ("V", "av")),
        (2, ("W", "aw")),
        (3, ("X", "ax")),
        (4, ("Y", "ay")),
        (5, ("Z", "az")),
    ]:
        cx, cw_k = alpha_cols[col_idx]
        raw_keys.append((lbl, sym, cx, row4_y, cw_k, row4_h))
    space_x = alpha_cols[6][0]
    space_w = (alpha_cols[7][0] + alpha_cols[7][1]) - space_x
    raw_keys.append(("space", "space", space_x, row4_y, space_w, row4_h))

    keys: list[dict[str, Any]] = []
    seen_syms: set[str] = set()
    for label, sym, x, y, w, h in raw_keys:
        if sym not in sym_map:
            raise RuntimeError(f"Unknown Firebird keymap symbol: {sym}")
        if sym in seen_syms:
            raise RuntimeError(f"Duplicate Firebird keymap symbol: {sym}")
        seen_syms.add(sym)
        kid = sym_map[sym]
        row = kid // cols
        col = kid % cols
        keys.append(
            {
                "label": label,
                "group": row,
                "bit": col,
                "x": x,
                "y": y + y_offset,
                "w": w,
                "h": h,
                "keymapRGB": None,
            }
        )

    expected_non_none = {s for s in sym_map if not s.startswith("none")}
    if seen_syms != expected_non_none:
        missing = expected_non_none - seen_syms
        raise RuntimeError(f"Missing Firebird keymap symbols: {missing}")

    data = {
        "id": "nspire",
        "displayName": "TI-Nspire CX CAS",
        "engine": "firebird",
        "skinImage": skin_out_name,
        "keymapImage": None,
        "imageWidth": skin_im.width,
        "imageHeight": skin_im.height,
        "lcdRect": lcd_rect,
        "lcdPixelWidth": 320,
        "lcdPixelHeight": 240,
        "touchpadRect": touchpad_rect,
        "keys": keys,
    }
    (SKINS_OUT_DIR / "nspire.json").write_text(
        json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    return data


def render_debug_overlay(skin_data: dict[str, Any]) -> Path:
    """Render debug visualization with dark backdrop, cyan lcdRect, orange touchpadRect, green keys."""
    skin_im = Image.open(SKINS_OUT_DIR / skin_data["skinImage"]).convert("RGBA")
    # Dark slate backdrop to verify alpha transparency & anti-aliased edge cleanliness
    canvas = Image.new("RGBA", skin_im.size, (34, 38, 44, 255))
    canvas = Image.alpha_composite(canvas, skin_im)

    overlay = Image.new("RGBA", skin_im.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    font = ImageFont.load_default()

    # Keys: semi-transparent green fill + green border + centered label
    for k in skin_data["keys"]:
        x0, y0 = k["x"], k["y"]
        x1, y1 = x0 + k["w"] - 1, y0 + k["h"] - 1
        draw.rectangle([x0, y0, x1, y1], fill=(0, 220, 80, 65), outline=(0, 255, 100, 230), width=2)
        lbl = k["label"]
        cx, cy = (x0 + x1) // 2, (y0 + y1) // 2
        draw.text((cx, cy), lbl, fill=(255, 255, 255, 255), font=font, anchor="mm")

    # Touchpad rect: orange
    tp = skin_data.get("touchpadRect")
    if tp is not None:
        x0, y0 = tp["x"], tp["y"]
        x1, y1 = x0 + tp["w"] - 1, y0 + tp["h"] - 1
        draw.rectangle([x0, y0, x1, y1], fill=(255, 140, 0, 40), outline=(255, 165, 0, 255), width=3)
        draw.text(((x0 + x1) // 2, y0 + 12), "TOUCHPAD", fill=(255, 200, 80, 255), font=font, anchor="mm")

    # LCD rect: cyan
    lcd = skin_data["lcdRect"]
    lx0, ly0 = lcd["x"], lcd["y"]
    lx1, ly1 = lx0 + lcd["w"] - 1, ly0 + lcd["h"] - 1
    draw.rectangle([lx0, ly0, lx1, ly1], fill=(0, 255, 255, 35), outline=(0, 255, 255, 255), width=3)
    draw.text(
        ((lx0 + lx1) // 2, (ly0 + ly1) // 2),
        f"LCD {skin_data['lcdPixelWidth']}x{skin_data['lcdPixelHeight']}",
        fill=(0, 255, 255, 255),
        font=font,
        anchor="mm",
    )

    out_im = Image.alpha_composite(canvas, overlay)
    out_path = DEBUG_OUT_DIR / f"skin_debug_{skin_data['id']}.png"
    out_im.save(out_path, "PNG")
    return out_path


def main() -> None:
    SKINS_OUT_DIR.mkdir(parents=True, exist_ok=True)
    DEBUG_OUT_DIR.mkdir(parents=True, exist_ok=True)

    all_skins: list[dict[str, Any]] = []
    for spec in TI84_SPECS:
        data = prepare_ti84_skin(spec)
        all_skins.append(data)
        dbg = render_debug_overlay(data)
        print(f"[OK] {data['id']}: {data['imageWidth']}x{data['imageHeight']}, keys={len(data['keys'])}, debug={dbg}")

    nspire_data = prepare_nspire_skin()
    all_skins.append(nspire_data)
    dbg = render_debug_overlay(nspire_data)
    print(f"[OK] {nspire_data['id']}: {nspire_data['imageWidth']}x{nspire_data['imageHeight']}, keys={len(nspire_data['keys'])}, debug={dbg}")


if __name__ == "__main__":
    main()
