#!/usr/bin/env python3
"""Sinh icon SVG (source art) + PNG trong suốt cho RoAgent.

Roblox GUI không render SVG trực tiếp: ImageLabel chỉ nhận ảnh raster
đã upload thành rbxassetid. Pipeline đúng là:

  1. python3 tools/make_icons.py          (sinh assets/icons/*.svg + *.png)
  2. Upload assets/icons/png/*.png lên Roblox Creator Dashboard
     (Development Items -> Decals) để lấy asset id cho từng icon.
  3. Điền id vào config.lua -> ui.iconAssets, vd:
       iconAssets = { robot = "rbxassetid://123456", gear = "rbxassetid://..." }
     HUD tự dùng ImageLabel khi có id; để trống "" thì fallback emoji.

Icon là nét trắng (stroke #FFFFFF) trên nền trong suốt, viewBox 24x24.
Muốn đổi màu/độ dày nét: sửa stroke/stroke-width trong template dưới đây
rồi chạy lại script.
"""

import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SVG_DIR = ROOT / "assets" / "icons"
PNG_DIR = SVG_DIR / "png"
SIZE = 96

TEMPLATE = """<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="#FFFFFF" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
{inner}
</svg>
"""

ICONS = {
    "robot": '<line x1="12" y1="2" x2="12" y2="6"/><circle cx="12" cy="3" r="1"/><rect x="4" y="7" width="16" height="12" rx="3"/><circle cx="9" cy="12" r="0.6" fill="#FFFFFF" stroke="none"/><circle cx="15" cy="12" r="0.6" fill="#FFFFFF" stroke="none"/><path d="M9 16h6"/><path d="M4 13H2M22 13h-2"/>',
    "gear": '<circle cx="12" cy="12" r="3.2"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3M4.9 4.9l2.1 2.1M17 17l2.1 2.1M19.1 4.9L17 7M7 17l-2.1 2.1"/>',
    "close": '<path d="M18 6L6 18M6 6l12 12"/>',
    "minus": '<path d="M5 12h14"/>',
    "log": '<path d="M10 6h11M10 12h11M10 18h11"/><circle cx="4.5" cy="6" r="0.7" fill="#FFFFFF" stroke="none"/><circle cx="4.5" cy="12" r="0.7" fill="#FFFFFF" stroke="none"/><circle cx="4.5" cy="18" r="0.7" fill="#FFFFFF" stroke="none"/>',
    "tools": '<path d="M14.7 6.3a4.2 4.2 0 0 0-5.4 5.4L3 18l3 3 6.3-6.3a4.2 4.2 0 0 0 5.4-5.4l-2.7 2.7-2.1-.5-.5-2.1 2.3-2.8z"/>',
    "memory": '<rect x="6" y="6" width="12" height="12" rx="2"/><rect x="10" y="10" width="4" height="4"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/>',
    "target": '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1.4" fill="#FFFFFF" stroke="none"/>',
    "thought": '<path d="M21 11.5a8.38 8.38 0 0 1-.9 3.8 8.5 8.5 0 0 1-7.6 4.7 8.38 8.38 0 0 1-3.8-.9L3 21l1.9-5.7a8.38 8.38 0 0 1-.9-3.8 8.5 8.5 0 0 1 4.7-7.6 8.38 8.38 0 0 1 3.8-.9h.5a8.48 8.48 0 0 1 8 8v.5z"/>',
    "prompt": '<rect x="2" y="4" width="20" height="16" rx="2"/><path d="M6 9l4 3-4 3M12 15h6"/>',
    "agents": '<rect x="8" y="2" width="8" height="4" rx="1"/><path d="M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2"/><path d="M9 12h6M9 16h4"/>',
    "send": '<path d="M22 2L11 13"/><path d="M22 2l-7 20-4-9-9-4 20-7z"/>',
    "save": '<path d="M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2z"/><path d="M17 21v-8H7v8M7 3v5h8"/>',
    "reset": '<polyline points="1 4 1 10 7 10"/><path d="M3.51 15a9 9 0 1 0 2.13-9.36L1 10"/>',
    "theme": '<path d="M16 3h5v5M4 20L21 3M21 16v5h-5M15 15l6 6M4 4l5 5"/>',
    "link": '<path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>',
    "key": '<circle cx="7.5" cy="15.5" r="4.5"/><path d="M11 12L20 3"/><path d="M16 7l3 3M13 10l3 3"/>',
    "model": '<path d="M21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z"/><path d="M3.3 7L12 12l8.7-5M12 22V12"/>',
    "check": '<polyline points="20 6 9 17 4 12"/>',
    "info": '<circle cx="12" cy="12" r="9"/><path d="M12 16v-5M12 8h.01"/>',
    "bug": '<circle cx="12" cy="14" r="5"/><path d="M9.5 6.5a2.5 2.5 0 0 1 5 0"/><path d="M7.2 11L3 8.5M7 16.5L2.8 19M16.8 11L21 8.5M17 16.5l4.2 2.5M9.5 19L8 22M14.5 19L16 22"/>',
    "fullscreen": '<path d="M8 3H5a2 2 0 0 0-2 2v3M16 3h3a2 2 0 0 1 2 2v3M16 21h3a2 2 0 0 0 2-2v-3M8 21H5a2 2 0 0 1-2-2v-3"/>',
}


def main() -> int:
    SVG_DIR.mkdir(parents=True, exist_ok=True)
    PNG_DIR.mkdir(parents=True, exist_ok=True)
    converter = shutil.which("rsvg-convert")
    if converter is None:
        converter = shutil.which("inkscape")

    made_png = 0
    for name, inner in sorted(ICONS.items()):
        svg_text = TEMPLATE.format(size=SIZE, inner=inner)
        ET.fromstring(svg_text)  # validate XML, fail fast on bad markup
        svg_path = SVG_DIR / f"{name}.svg"
        svg_path.write_text(svg_text, encoding="utf-8")
        print(f"svg  {svg_path.relative_to(ROOT)}")

        if converter:
            png_path = PNG_DIR / f"{name}.png"
            if "rsvg-convert" in converter:
                cmd = [converter, "-w", str(SIZE), "-h", str(SIZE), str(svg_path), "-o", str(png_path)]
            else:  # inkscape CLI
                cmd = [
                    converter,
                    str(svg_path),
                    f"--export-filename={png_path}",
                    f"--export-width={SIZE}",
                    f"--export-height={SIZE}",
                ]
            subprocess.run(cmd, check=True)
            made_png += 1
            print(f"png  {png_path.relative_to(ROOT)}")

    print(f"\nDone: {len(ICONS)} SVG, {made_png} PNG (96x96, transparent).")
    if not converter:
        print("WARNING: không tìm thấy rsvg-convert/inkscape — chỉ sinh SVG.", file=sys.stderr)
        print("Cài librsvg (apt install librsvg2-bin) rồi chạy lại để có PNG.", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
