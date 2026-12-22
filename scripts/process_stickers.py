#!/usr/bin/env python3
"""
Process raw green-screen (#00FF00) pan Sergiusz stickers into:
  - StickersPNG/<name>.png (618x618 RGBA sRGB < 500 KB)
  - PanSergiuszStickers/Stickers/<name>.png (copy of 618x618)
  - StickersExtension/Stickers.xcstickers/Sticker Pack.stickerpack/<name>.sticker/ (<name>.png + Contents.json)
  - StickersTelegram/<name>.png (512x512 RGBA sRGB < 350 KB)
  - AppIcon-1024.png + all 12 iMessage App Icon sizes
  - App Store marketing screenshots (iPhone 6.7" 1290x2796 and iPad Pro 13" 2048x2732)
"""

import io
import json
import os
import subprocess
from collections import deque
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path("/Users/sergiuszmalcew/projects/pan-Sergiusz-Stickers")
RAW_DIR = ROOT / "raw_stickers"
PNG_DIR = ROOT / "StickersPNG"
APP_STICKERS_DIR = ROOT / "PanSergiuszStickers" / "Stickers"
PACK_DIR = ROOT / "StickersExtension" / "Stickers.xcstickers" / "Sticker Pack.stickerpack"
TG_DIR = ROOT / "StickersTelegram"
APPICON_PATH = ROOT / "PanSergiuszStickers" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon-1024.png"
IMSG_ICON_DIR = ROOT / "StickersExtension" / "Stickers.xcstickers" / "iMessage App Icon.stickersiconset"
SHOTS_DIR = ROOT / "build" / "appstore_screenshots"

STICKERS = [
    ("01-hello", "Привет"),
    ("02-heart", "Сердечко"),
    ("03-thumbs-up", "Класс"),
    ("04-wow", "Ого"),
    ("05-coffee", "Кофе"),
    ("06-laugh", "Смех"),
    ("07-kiss", "Поцелуй"),
    ("08-sleepy", "Спокойной ночи"),
    ("09-sad", "Грустно"),
    ("10-thanks", "Спасибо"),
    ("11-angry", "Злюсь"),
    ("12-thinking", "Думаю"),
    ("13-ok", "Окей"),
    ("14-hug", "Обнимашки"),
    ("15-party", "Ура!"),
    ("16-shrug", "Не знаю"),
]

SRGB_PROFILE_PATH = Path("/System/Library/ColorSync/Profiles/sRGB Profile.icc")
SRGB_ICC = SRGB_PROFILE_PATH.read_bytes() if SRGB_PROFILE_PATH.exists() else None


def is_green_bg(r: int, g: int, b: int) -> bool:
    """Detect chroma-key green background pixels."""
    return g > 140 and (g - max(r, b)) > 45


def remove_green_background(img: Image.Image) -> Image.Image:
    """Flood-fill from edges to remove chroma-key green + clean green fringe on white border."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()

    visited = bytearray(w * h)
    q = deque()

    # Seed all border pixels
    for x in range(w):
        for y in (0, h - 1):
            r, g, b, _ = px[x, y]
            if is_green_bg(r, g, b):
                idx = y * w + x
                if not visited[idx]:
                    visited[idx] = 1
                    q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            r, g, b, _ = px[x, y]
            if is_green_bg(r, g, b):
                idx = y * w + x
                if not visited[idx]:
                    visited[idx] = 1
                    q.append((x, y))

    # Also seed any interior pockets of pure green (e.g. between arm and body)
    for y in range(0, h, 4):
        for x in range(0, w, 4):
            r, g, b, _ = px[x, y]
            if g > 200 and r < 80 and b < 80:
                idx = y * w + x
                if not visited[idx]:
                    visited[idx] = 1
                    q.append((x, y))

    while q:
        cx, cy = q.popleft()
        px[cx, cy] = (0, 0, 0, 0)
        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx
                if not visited[idx]:
                    r, g, b, _ = px[nx, ny]
                    if is_green_bg(r, g, b):
                        visited[idx] = 1
                        q.append((nx, ny))

    # De-fringe: pixels adjacent to transparent that have green spill -> neutralize to white or semi-transparent
    for y in range(1, h - 1):
        for x in range(1, w - 1):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            # Check if near transparent
            near_bg = (
                px[x - 1, y][3] == 0
                or px[x + 1, y][3] == 0
                or px[x, y - 1][3] == 0
                or px[x, y + 1][3] == 0
            )
            if near_bg:
                excess_g = g - max(r, b)
                if excess_g > 15:
                    # Pure fringe pixel on the outer edge of white border
                    # Blend alpha based on how much non-green luminance it has
                    whiteness = min(r, b)
                    if whiteness < 120:
                        px[x, y] = (255, 255, 255, 0)
                    else:
                        new_a = max(0, min(255, int((whiteness - 80) * 1.45)))
                        px[x, y] = (255, 255, 255, new_a)
            elif g - max(r, b) > 25 and min(r, b) > 140:
                # Slight green spill on white border interior pixel
                m = max(r, b)
                px[x, y] = (r, m, b, a)

    return rgba


def fit_square(rgba: Image.Image, size: int, padding_ratio: float = 0.04) -> Image.Image:
    bbox = rgba.getbbox()
    if bbox:
        rgba = rgba.crop(bbox)
    w, h = rgba.size
    inner = int(size * (1.0 - 2 * padding_ratio))
    scale = min(inner / w, inner / h)
    nw, nh = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
    resized = rgba.resize((nw, nh), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.paste(resized, ((size - nw) // 2, (size - nh) // 2), resized)
    return canvas


def save_srgb_png(img: Image.Image, dest: Path, max_bytes: int) -> int:
    dest.parent.mkdir(parents=True, exist_ok=True)
    kwargs = {"format": "PNG", "optimize": True, "compress_level": 9}
    if SRGB_ICC:
        kwargs["icc_profile"] = SRGB_ICC
    buf = io.BytesIO()
    img.save(buf, **kwargs)
    data = buf.getvalue()
    if len(data) > max_bytes:
        # Quantize carefully with alpha preserved via FASTOCTREE
        quant = img.quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG)
        buf = io.BytesIO()
        q_kwargs = {"format": "PNG", "optimize": True, "compress_level": 9}
        if SRGB_ICC:
            q_kwargs["icc_profile"] = SRGB_ICC
        quant.save(buf, **q_kwargs)
        data = buf.getvalue()
    dest.write_bytes(data)
    return len(data)


def generate_icons(hero_rgba: Image.Image) -> None:
    """Generate 1024x1024 AppIcon and all 12 iMessage App Icon sizes."""
    # Create clean modern slate-blue background with subtle geometric dots
    bg = Image.new("RGB", (1024, 1024), (235, 242, 252))
    draw = ImageDraw.Draw(bg)
    dot_color = (212, 226, 247)
    step = 170
    for y in range(60, 1024, step):
        for x in range(60, 1024, step):
            draw.ellipse((x - 34, y - 34, x + 34, y + 34), fill=dot_color)

    # Paste hero sticker large and centered
    bbox = hero_rgba.getbbox()
    cropped = hero_rgba.crop(bbox) if bbox else hero_rgba
    scale = min(920 / cropped.width, 920 / cropped.height)
    nw, nh = int(cropped.width * scale), int(cropped.height * scale)
    hero_resized = cropped.resize((nw, nh), Image.Resampling.LANCZOS)
    bg.paste(hero_resized, ((1024 - nw) // 2, 1024 - nh - 20), hero_resized)

    APPICON_PATH.parent.mkdir(parents=True, exist_ok=True)
    save_kwargs = {"format": "PNG", "optimize": True}
    if SRGB_ICC:
        save_kwargs["icc_profile"] = SRGB_ICC
    bg.save(APPICON_PATH, **save_kwargs)

    # Create landscape 1024x768 version for 4:3 iMessage icons
    bg_land = Image.new("RGB", (1024, 768), (235, 242, 252))
    draw_l = ImageDraw.Draw(bg_land)
    for y in range(50, 768, 150):
        for x in range(60, 1024, 170):
            draw_l.ellipse((x - 30, y - 30, x + 30, y + 30), fill=dot_color)
    scale_l = min(720 / cropped.width, 720 / cropped.height)
    nw_l, nh_l = int(cropped.width * scale_l), int(cropped.height * scale_l)
    hero_l = cropped.resize((nw_l, nh_l), Image.Resampling.LANCZOS)
    bg_land.paste(hero_l, ((1024 - nw_l) // 2, 768 - nh_l - 10), hero_l)

    imsg_specs = [
        ("icon-29x29-iphone@2x.png", 58, 58, True),
        ("icon-29x29-iphone@3x.png", 87, 87, True),
        ("icon-29x29-ipad@2x.png", 58, 58, True),
        ("icon-60x45-iphone@2x.png", 120, 90, False),
        ("icon-60x45-iphone@3x.png", 180, 135, False),
        ("icon-67x50-ipad@2x.png", 134, 100, False),
        ("icon-74x55-ipad@2x.png", 148, 110, False),
        ("icon-27x20-universal@2x.png", 54, 40, False),
        ("icon-27x20-universal@3x.png", 81, 60, False),
        ("icon-32x24-universal@2x.png", 64, 48, False),
        ("icon-32x24-universal@3x.png", 96, 72, False),
        ("icon-1024x768-ios-marketing@1x.png", 1024, 768, False),
    ]
    IMSG_ICON_DIR.mkdir(parents=True, exist_ok=True)
    for fname, w, h, is_sq in imsg_specs:
        src = bg if is_sq else bg_land
        resized = src.resize((w, h), Image.Resampling.LANCZOS)
        resized.save(IMSG_ICON_DIR / fname, **save_kwargs)
    print(f"✓ Generated AppIcon-1024.png and {len(imsg_specs)} iMessage icons")


def load_font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    candidates = [
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
    ]
    for p in candidates:
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size=size)
            except Exception:
                continue
    return ImageFont.load_default()


def generate_screenshots() -> None:
    """Generate 3 iPhone 6.7" (1290x2796) and 3 iPad Pro 13" (2048x2732) screenshots."""
    loaded = {}
    for slug, _ in STICKERS:
        p = PNG_DIR / f"{slug}.png"
        if p.exists():
            loaded[slug] = Image.open(p).convert("RGBA")
    if len(loaded) < 16:
        print(f"⚠ Skipping App Store screenshots: only {len(loaded)}/16 stickers processed")
        return

    for device, (W, H) in [("iphone", (1290, 2796)), ("ipad", (2048, 2732))]:
        out_dir = SHOTS_DIR / device
        out_dir.mkdir(parents=True, exist_ok=True)
        is_ipad = device == "ipad"

        # 01_gallery.png — Hero 2x4 showcase
        bg = Image.new("RGB", (W, H), (242, 247, 255))
        draw = ImageDraw.Draw(bg)
        title_f = load_font(120 if not is_ipad else 140, bold=True)
        sub_f = load_font(48 if not is_ipad else 56, bold=False)
        draw.text((W // 2, int(H * 0.055)), "pan Sergiusz", fill=(26, 36, 56), font=title_f, anchor="mt")
        draw.text((W // 2, int(H * 0.112)), "16 Expressive iMessage Stickers", fill=(95, 110, 138), font=sub_f, anchor="mt")

        card_m = int(W * 0.055)
        card_top = int(H * 0.155)
        card_bot = H - int(H * 0.04)
        draw.rounded_rectangle((card_m, card_top, W - card_m, card_bot), radius=56, fill=(255, 255, 255))

        featured = ["01-hello", "02-heart", "15-party", "04-wow", "03-thumbs-up", "14-hug", "13-ok", "05-coffee"]
        cols, rows = (2, 4) if not is_ipad else (4, 2)
        cell_w = (W - 2 * card_m - 120) // cols
        cell_h = (card_bot - card_top - 120) // rows
        st_size = int(min(cell_w, cell_h) * 0.84)
        for idx, slug in enumerate(featured):
            r, c = divmod(idx, cols)
            cx = card_m + 60 + c * cell_w + cell_w // 2
            cy = card_top + 60 + r * cell_h + cell_h // 2
            st = loaded[slug].resize((st_size, st_size), Image.Resampling.LANCZOS)
            bg.paste(st, (cx - st_size // 2, cy - st_size // 2), st)
        bg.save(out_dir / "01_gallery.png", format="PNG", optimize=True)

        # 02_imessage_chat.png — Mock iMessage conversation
        bg2 = Image.new("RGB", (W, H), (242, 247, 255))
        draw2 = ImageDraw.Draw(bg2)
        draw2.text((W // 2, int(H * 0.055)), "Express Every Mood", fill=(26, 36, 56), font=title_f, anchor="mt")
        draw2.text((W // 2, int(H * 0.112)), "Send straight from iMessage", fill=(95, 110, 138), font=sub_f, anchor="mt")
        draw2.rounded_rectangle((card_m, card_top, W - card_m, card_bot), radius=56, fill=(255, 255, 255))

        # Top contact bar
        bar_h = 170
        draw2.rounded_rectangle((card_m, card_top, W - card_m, card_top + bar_h), radius=56, fill=(246, 247, 250))
        draw2.rectangle((card_m, card_top + 80, W - card_m, card_top + bar_h), fill=(246, 247, 250))
        av = loaded["01-hello"].resize((90, 90), Image.Resampling.LANCZOS)
        bg2.paste(av, (W // 2 - 45, card_top + 18), av)
        draw2.text((W // 2, card_top + 120), "pan Sergiusz", fill=(30, 30, 36), font=load_font(34, bold=True), anchor="mt")

        msg_f = load_font(40 if not is_ipad else 46)
        y = card_top + bar_h + 60
        # Incoming message 1
        draw2.rounded_rectangle((card_m + 50, y, card_m + 520, y + 92), radius=40, fill=(230, 232, 238))
        draw2.text((card_m + 84, y + 46), "Hey! Ready for coffee?", fill=(28, 28, 34), font=msg_f, anchor="lm")
        y += 116
        st1 = loaded["05-coffee"].resize((380, 380), Image.Resampling.LANCZOS)
        bg2.paste(st1, (card_m + 60, y), st1)
        y += 420

        # Outgoing message
        bx2 = W - card_m - 50
        draw2.rounded_rectangle((bx2 - 540, y, bx2, y + 92), radius=40, fill=(10, 132, 255))
        draw2.text((bx2 - 506, y + 46), "Always! Best news ever!", fill=(255, 255, 255), font=msg_f, anchor="lm")
        y += 116
        st2 = loaded["04-wow"].resize((380, 380), Image.Resampling.LANCZOS)
        bg2.paste(st2, (bx2 - 400, y), st2)
        y += 420

        # Incoming message 2
        draw2.rounded_rectangle((card_m + 50, y, card_m + 420, y + 92), radius=40, fill=(230, 232, 238))
        draw2.text((card_m + 84, y + 46), "See you in 10!", fill=(28, 28, 34), font=msg_f, anchor="lm")
        y += 116
        st3 = loaded["13-ok"].resize((380, 380), Image.Resampling.LANCZOS)
        bg2.paste(st3, (card_m + 60, y), st3)

        # Bottom iMessage bar
        draw2.rounded_rectangle((card_m + 50, card_bot - 120, W - card_m - 50, card_bot - 40), radius=40, fill=(242, 243, 247))
        draw2.text((card_m + 100, card_bot - 80), "+   pan Sergiusz • iMessage Stickers", fill=(120, 126, 140), font=load_font(34), anchor="lm")
        bg2.save(out_dir / "02_imessage_chat.png", format="PNG", optimize=True)

        # 03_full_pack.png — All 16 Stickers 4x4
        bg3 = Image.new("RGB", (W, H), (242, 247, 255))
        draw3 = ImageDraw.Draw(bg3)
        draw3.text((W // 2, int(H * 0.055)), "All 16 Stickers", fill=(26, 36, 56), font=title_f, anchor="mt")
        draw3.text((W // 2, int(H * 0.112)), "High-res PNGs with crisp border", fill=(95, 110, 138), font=sub_f, anchor="mt")
        draw3.rounded_rectangle((card_m, card_top, W - card_m, card_bot), radius=56, fill=(255, 255, 255))

        cell_w4 = (W - 2 * card_m - 80) // 4
        cell_h4 = (card_bot - card_top - 100) // 4
        st4 = int(min(cell_w4, cell_h4) * 0.86)
        for idx, (slug, _) in enumerate(STICKERS):
            r, c = divmod(idx, 4)
            cx = card_m + 40 + c * cell_w4 + cell_w4 // 2
            cy = card_top + 50 + r * cell_h4 + cell_h4 // 2
            st = loaded[slug].resize((st4, st4), Image.Resampling.LANCZOS)
            bg3.paste(st, (cx - st4 // 2, cy - st4 // 2), st)
        bg3.save(out_dir / "03_full_pack.png", format="PNG", optimize=True)

    print("✓ Generated App Store screenshots (iPhone 6.7\" + iPad Pro 13\")")


def main() -> None:
    processed = 0
    hero = None
    for slug, title in STICKERS:
        src = None
        for ext in (".png", ".jpg", ".jpeg", ".webp"):
            cand = RAW_DIR / f"{slug}{ext}"
            if cand.exists():
                src = cand
                break
        if not src:
            print(f"  ⏳ Missing raw sticker: {slug}")
            continue

        img = Image.open(src)
        rgba = remove_green_background(img)
        if slug == "01-hello":
            hero = rgba

        # 618x618 for iMessage (< 500 KB)
        imsg = fit_square(rgba, 618, padding_ratio=0.03)
        png_bytes = save_srgb_png(imsg, PNG_DIR / f"{slug}.png", max_bytes=490_000)

        # Copy to SwiftUI app bundle
        APP_STICKERS_DIR.mkdir(parents=True, exist_ok=True)
        (APP_STICKERS_DIR / f"{slug}.png").write_bytes((PNG_DIR / f"{slug}.png").read_bytes())

        # Copy to StickersExtension .stickerpack
        st_dir = PACK_DIR / f"{slug}.sticker"
        st_dir.mkdir(parents=True, exist_ok=True)
        (st_dir / f"{slug}.png").write_bytes((PNG_DIR / f"{slug}.png").read_bytes())
        (st_dir / "Contents.json").write_text(
            json.dumps({"info": {"author": "xcode", "version": 1}, "properties": {"filename": f"{slug}.png"}}, indent=2)
        )

        # 512x512 for Telegram (< 350 KB)
        tg = fit_square(rgba, 512, padding_ratio=0.03)
        tg_bytes = save_srgb_png(tg, TG_DIR / f"{slug}.png", max_bytes=340_000)

        print(f"  ✓ {slug} ({title}): iMessage={png_bytes//1024}KB, Telegram={tg_bytes//1024}KB")
        processed += 1

    print(f"\nProcessed {processed}/{len(STICKERS)} stickers.")
    if hero is not None:
        generate_icons(hero)
    if processed == len(STICKERS):
        generate_screenshots()


if __name__ == "__main__":
    main()
