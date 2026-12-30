#!/usr/bin/env python3
"""Hurunagus's login and boot look: Omarchy's plymouth `omarchy` theme, as the
Fedora Hurunagus images ship it.

system_files/usr/share/plymouth/themes/omarchy is omedora's default/plymouth/
payload (the Fedora omedora-settings RPM skips it): a flat 0x1a1b26 background
with the Omarchy wordmark (logo.png, 800x188) centred. On these images the boot
splash is plymouth, not Omarchy's mkinitcpio `omarchy-splash` hook (that one is
a busybox-initramfs sway+quickshell splash; the bootc chain builds a dracut
systemd initramfs, and dracut's 45plymouth module is the supported splash
there).

This script, run from the build scripts after system_files/ (and before the
kernel phase's dracut builds the initramfs), makes that splash Hurunagus:

  1. Renders /usr/share/plymouth/themes/omarchy/logo.png from the payload's
     Hurunagus wordmark (system_files/usr/share/omarchy/logo.svg, 800x188
     pixel grid) in the shipped theme's accent colour, shaded into seven
     horizontal bands exactly as the login screen's Logo.qml shades it
     (same five-step lightness/saturation curve, mapped onto the wordmark's
     7-row grid).  Pure stdlib: no PIL in the image, PNG is written by hand.
  2. Recolours the theme script's background (omarchy.script's two
     SetBackground*Color calls) to the shipped theme's background, so the
     splash hands over to the login screen without a colour jump.

Inputs are the same files the desktop uses: /usr/share/hurunagus/theme.conf
names the theme, its colors.toml carries accent/background, and logo.svg is
the wordmark (already the Hurunagus one in this repo's system_files/).
Fails loudly if any anchor it rewrites is not what it expects.
"""

import re
import struct
import sys
import zlib
from pathlib import Path

SVG = Path("/usr/share/omarchy/logo.svg")
THEME_CONF = Path("/usr/share/hurunagus/theme.conf")
THEME_COLORS_DIR = Path("/usr/share/hurunagus/config/.config/omarchy/themes")
PLYMOUTH_DIR = Path("/usr/share/plymouth/themes/omarchy")

# The wordmark grid (see logo.svg): 800x188 viewBox, 14x14 cells on a 14px
# pitch, inset x=29 y=45, 7 rows.  Logo.qml hardcodes the same numbers.
VIEW_W, VIEW_H = 800, 188
CELL = 14
GRID_X0, GRID_Y0 = 29, 45
ROWS = 7

# Band slices (start_row, end_row) for the 7-row grid, and the same
# lightness/saturation curve Logo.qml's bands property uses.  Keep the two in
# step: the login screen (QML) and the boot splash (this PNG) must match.
BANDS = [0, 1, 2, 3, 4, 5, 6, 7]


def die(msg):
    print(f"boot-splash-branding: error: {msg}", file=sys.stderr)
    sys.exit(1)


def hex_to_rgb(value):
    value = value.strip().strip('"').lstrip("#")
    if not re.fullmatch(r"[0-9a-fA-F]{6}", value):
        die(f"not a six-digit hex colour: {value!r}")
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4))


def rgb_to_hsl(r, g, b):
    """paint.qt's QColor::toHslF semantics: h, s, l in 0..1."""
    r, g, b = r / 255.0, g / 255.0, b / 255.0
    mx, mn = max(r, g, b), min(r, g, b)
    l = (mx + mn) / 2.0
    if mx == mn:
        return 0.0, 0.0, l
    d = mx - mn
    s = d / (1.0 - abs(2.0 * l - 1.0))
    if mx == r:
        h = ((g - b) / d) % 6.0
    elif mx == g:
        h = (b - r) / d + 2.0
    else:
        h = (r - g) / d + 4.0
    return h / 6.0, s, l


def hsl_to_rgb(h, s, l):
    def hue(p, q, t):
        t = t % 1.0
        if t < 1 / 6:
            return p + (q - p) * 6 * t
        if t < 1 / 2:
            return q
        if t < 2 / 3:
            return p + (q - p) * (2 / 3 - t) * 6
        return p

    if s == 0:
        r = g = b = l
    else:
        q = l * (1 + s) if l < 0.5 else l + s - l * s
        p = 2 * l - q
        r, g, b = hue(p, q, h + 1 / 3), hue(p, q, h), hue(p, q, h - 1 / 3)
    return tuple(max(0, min(255, round(c * 255))) for c in (r, g, b))


def band_colors(accent_hex):
    """The seven band colours for one accent, identical to Logo.qml bands."""
    h, s, l = rgb_to_hsl(*hex_to_rgb(accent_hex))
    mid = max(0.45, min(0.72, l))
    spec = [
        (min(0.92, mid + (1 - mid) * 0.62), s),
        (min(0.88, mid + (1 - mid) * 0.45), s),
        (min(0.84, mid + (1 - mid) * 0.30), s),
        (mid, s),
        (max(0.28, mid * 0.84), s * 0.85),
        (max(0.24, mid * 0.66), s * 0.65),
        (max(0.18, mid * 0.45), s * 0.50),
    ]
    assert len(spec) == ROWS
    return [hsl_to_rgb(h, sat, lig) for lig, sat in spec]


def parse_wordmark(svg_text):
    """The Hurunagus wordmark's cells as (col, row) on the 14px grid."""
    m = re.search(r'<svg[^>]*width="(\d+)"[^>]*height="(\d+)"', svg_text)
    if not m or (int(m.group(1)), int(m.group(2))) != (VIEW_W, VIEW_H):
        die(f"logo.svg is not the 800x188 Hurunagus wordmark any more: {svg_text[:120]!r}")
    cells = []
    for x, y, w, h in re.findall(
        r'<rect x="(\d+)" y="(\d+)" width="(\d+)" height="(\d+)"', svg_text
    ):
        x, y, w, h = int(x), int(y), int(w), int(h)
        if w != CELL or h != CELL:
            die(f"unexpected cell size {w}x{h} at {x},{y} in logo.svg")
        dx, dy = x - GRID_X0, y - GRID_Y0
        if dx < 0 or dy < 0 or dx % CELL or dy % CELL:
            die(f"cell at {x},{y} is off the 14px grid")
        col, row = dx // CELL, dy // CELL
        if row >= ROWS:
            die(f"cell row {row} outside the {ROWS}-row grid")
        cells.append((col, row))
    if not cells:
        die("logo.svg has no <rect> cells")
    return cells


def write_png(path, width, height, pixels):
    """pixels: bytes, RGBA8 rows top to bottom (unfiltered scanlines)."""
    stride = width * 4
    raw = b"".join(b"\x00" + pixels[y * stride : (y + 1) * stride] for y in range(height))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    path.write_bytes(png)


def render_logo(cells, colors, out):
    buf = bytearray(VIEW_W * VIEW_H * 4)
    for col, row in cells:
        r, g, b = colors[row]
        x0, y0 = GRID_X0 + col * CELL, GRID_Y0 + row * CELL
        for y in range(y0, y0 + CELL):
            start = (y * VIEW_W + x0) * 4
            buf[start : start + CELL * 4] = bytes((r, g, b, 255)) * CELL
    write_png(out, VIEW_W, VIEW_H, bytes(buf))


def patch_plymouth_background(script, rgb, theme_name, hexcolor):
    text = script.read_text()
    want = ", ".join((f"{c / 255:.3f}" for c in rgb))
    lines = text.splitlines(keepends=True)
    patched = 0
    # The first two calls are the theme's boot background (top of the script);
    # the shutdown branch later sets (0, 0, 0) again and stays black.
    for i, line in enumerate(lines):
        if patched == 2:
            break
        m = re.fullmatch(r"Window\.SetBackground(Top|Bottom)Color\([\d., ]+\);\n?", line)
        if not m:
            continue
        if patched == 0:
            lines[i] = (
                f"# Hurunagus: the shipped theme's background ({theme_name} {hexcolor}),\n"
                "# so the boot splash hands over to the login screen without a colour jump.\n"
                f"Window.SetBackgroundTopColor({want});\n"
            )
        else:
            lines[i] = f"Window.SetBackgroundBottomColor({want});\n"
        patched += 1
    if patched != 2:
        die(
            f"omarchy.script: expected the two SetBackground*Color calls, found {patched}"
        )
    script.write_text("".join(lines))
    written = script.read_text()
    for kind in ("Top", "Bottom"):
        if f"Window.SetBackground{kind}Color({want});" not in written:
            die(f"omarchy.script: SetBackground{kind}Color patch did not land")
    return want


def main():
    theme = re.search(r'^THEME="([^"]+)"', THEME_CONF.read_text(), re.M)
    if not theme:
        die(f"no THEME= in {THEME_CONF}")
    theme = theme.group(1)
    colors_toml = THEME_COLORS_DIR / theme / "colors.toml"
    if not colors_toml.is_file():
        die(f"{colors_toml} not found (payload themes missing?)")
    text = colors_toml.read_text()
    accent = re.search(r'^accent = "([^"]+)"', text, re.M)
    background = re.search(r'^background = "([^"]+)"', text, re.M)
    if not accent or not background:
        die(f"no accent/background in {colors_toml}")
    accent, background = accent.group(1), background.group(1)

    cells = parse_wordmark(SVG.read_text())
    colors = band_colors(accent)
    logo = PLYMOUTH_DIR / "logo.png"
    render_logo(cells, colors, logo)
    print(
        f"plymouth logo.png: {len(cells)} cells, 7 bands of {accent} on {background} "
        f"({theme})"
    )

    script = PLYMOUTH_DIR / "omarchy.script"
    if not script.is_file():
        die(f"{script} not found")
    rgb = hex_to_rgb(background)
    want = ", ".join(f"{c / 255:.3f}" for c in rgb)
    if f"SetBackgroundTopColor({want})" in script.read_text():
        print(f"plymouth background: already {theme} {background}")
    else:
        patch_plymouth_background(script, rgb, theme, background)
        print(f"plymouth background: patched to {theme} {background}")


if __name__ == "__main__":
    main()
