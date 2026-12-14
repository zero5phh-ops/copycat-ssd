"""Draws the CopyCat SSD screens as SVG (390x844, iPhone points).
FigCraft imports them as editable frames: see design/build.sh."""
import base64, pathlib

HERE = pathlib.Path(__file__).parent
ICON = base64.b64encode((HERE.parent / "CopyCatSSD/Assets.xcassets/AppIcon.appiconset/AppIcon.png").read_bytes()).decode()

W, H = 390, 844
BG = "#F6F3EF"
INK = "#2B1D14"
SUB = "#8A7B70"
ORANGE = "#FF7A3D"
ORANGE2 = "#FFB347"
CARD = "#FFFFFF"
GREEN = "#2FB36B"
FONT = "PingFang SC, SF Pro Text, Helvetica"

PHOTOS = [  # gradient pairs standing in for photos
    ("#7FB7E8", "#2E5E8C"), ("#F7C59F", "#E07A5F"), ("#A8D5A2", "#3E7C59"), ("#F2D16B", "#D08C2C"),
    ("#C3B1E1", "#6B5B95"), ("#F4A7B9", "#C0506E"), ("#9AD1D4", "#3D7F86"), ("#E9C46A", "#8D6A1F"),
    ("#B5C99A", "#5B7042"), ("#FFD6A5", "#FF8C42"), ("#A0C4FF", "#4361EE"), ("#D4A373", "#7F5539"),
    ("#BDE0FE", "#5390D9"), ("#FFAFCC", "#D45D79"), ("#CDB4DB", "#7B5EA7"),
]


def text(x, y, s, size=15, weight=400, color=INK, anchor="start", opacity=1):
    return (f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" '
            f'fill="{color}" text-anchor="{anchor}" opacity="{opacity}">{s}</text>')


def rect(x, y, w, h, fill, r=0, extra=""):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" {extra}/>'


def defs():
    out = ['<defs>',
           f'<linearGradient id="og" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{ORANGE2}"/><stop offset="1" stop-color="{ORANGE}"/></linearGradient>']
    for i, (a, b) in enumerate(PHOTOS):
        out.append(f'<linearGradient id="p{i}" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient>')
    out.append('</defs>')
    return "".join(out)


def status_bar(dark=False):
    c = "#FFFFFF" if dark else INK
    return text(32, 34, "9:41", 16, 600, c) + rect(326, 22, 26, 12, "none", 3, f'stroke="{c}" stroke-width="1.5"') + rect(329, 25, 18, 6, c, 1.5)


def tab_bar(active):
    out = [rect(0, 760, W, 84, "#FFFFFFF2"), rect(0, 760, W, 0.5, "#E5DED7")]
    for i, (label, icon) in enumerate([("备份", "M-8 4 L0 12 L8 4 M0 -8 L0 12"), ("相簿", None)]):
        cx = 97 + i * 196
        col = ORANGE if active == i else "#B0A59C"
        if icon:
            out.append(f'<path transform="translate({cx},790)" d="{icon}" stroke="{col}" stroke-width="2.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>')
            out.append(rect(cx - 11, 803, 22, 2.4, col, 1.2))
        else:
            out.append(rect(cx - 11, 779, 22, 18, "none", 4, f'stroke="{col}" stroke-width="2.2"'))
            out.append(f'<path d="M{cx-9} 795 L{cx-3} {789} L{cx+2} {793} L{cx+5} {790} L{cx+9} {795}" stroke="{col}" stroke-width="2" fill="none" stroke-linejoin="round"/>')
        out.append(text(cx, 822, label, 11, 600, col, "middle"))
    out.append(rect(128, 830, 134, 5, INK, 2.5))
    return "".join(out)


def screen(body, dark=False):
    bg = "#0E0B09" if dark else BG
    return (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{W}" height="{H}" viewBox="0 0 {W} {H}">'
            + defs() + rect(0, 0, W, H, bg) + status_bar(dark) + body + "</svg>")


# ---------- 1. Backup ----------
def backup():
    b = []
    b.append(f'<image x="20" y="62" width="44" height="44" href="data:image/png;base64,{ICON}" clip-path="inset(0 round 11px)"/>')
    b.append(text(76, 82, "CopyCat SSD", 22, 700))
    b.append(text(76, 101, "插上就备份，只复制新的", 13, 400, SUB))
    # drive card
    b.append(rect(16, 124, 358, 112, CARD, 18))
    b.append(rect(32, 142, 40, 40, "#EAF7EF", 12))
    b.append(rect(42, 154, 20, 16, "none", 3, f'stroke="{GREEN}" stroke-width="2"'))
    b.append(rect(46, 165, 4, 2, GREEN, 1))
    b.append(text(84, 158, "Samsung T7 › iPhone 备份", 16, 600))
    b.append(f'<circle cx="89" cy="176" r="4" fill="{GREEN}"/>' + text(98, 181, "已连接 · 剩余 612 GB / 1 TB", 13, 400, SUB))
    b.append(rect(32, 202, 326, 8, "#F0EBE6", 4) + rect(32, 202, 130, 8, "url(#og)", 4))
    b.append(text(32, 226, "换一个资料夹", 13, 600, ORANGE))
    # stats
    b.append(rect(16, 250, 358, 96, CARD, 18))
    for i, (n, l) in enumerate([("12,480", "手机里"), ("12,262", "已备份"), ("218", "待备份")]):
        cx = 76 + i * 119
        b.append(text(cx, 292, n, 24, 700, ORANGE if i == 2 else INK, "middle"))
        b.append(text(cx, 318, l, 12, 400, SUB, "middle"))
        if i:
            b.append(rect(cx - 60, 270, 0.6, 56, "#EAE3DC"))
    # progress (running state)
    b.append(rect(16, 360, 358, 150, CARD, 18))
    b.append(text(32, 390, "正在备份", 16, 700) + text(358, 390, "136 / 218", 14, 600, SUB, "end"))
    b.append(rect(32, 404, 326, 10, "#F0EBE6", 5) + rect(32, 404, 203, 10, "url(#og)", 5))
    b.append(text(32, 438, "IMG_8841.HEIC", 13, 500, INK))
    b.append(text(32, 460, "已写入 3.2 GB", 13, 400, SUB) + text(358, 460, "182 MB/秒", 13, 400, SUB, "end"))
    b.append(rect(32, 474, 326, 24, "#FFF1EA", 12) + text(195, 491, "■  停止", 13, 600, ORANGE, "middle"))
    # big button (idle state shown as preview)
    b.append(rect(16, 524, 358, 54, "url(#og)", 27) + text(195, 557, "开始备份", 18, 700, "#FFFFFF", "middle"))
    # extras
    b.append(rect(16, 592, 358, 104, CARD, 18))
    b.append(text(32, 626, "👤  导出联系人", 15, 500) + text(358, 626, "上次 12/14 ›", 13, 400, SUB, "end"))
    b.append(rect(32, 644, 326, 0.6, "#EAE3DC"))
    b.append(text(32, 676, "📅  导出日历", 15, 500) + text(358, 676, "未导出 ›", 13, 400, SUB, "end"))
    b.append(text(195, 724, "🔒 在手机删掉的照片，SSD 里永远保留", 12, 500, SUB, "middle"))
    b.append(tab_bar(0))
    return screen("".join(b))


def thumb(i, x, y, s, badge=None, selected=None):
    out = [rect(x, y, s, s, f"url(#p{i % len(PHOTOS)})", 4)]
    if badge == "video":
        out.append(text(x + s - 6, y + s - 7, "0:32", 11, 600, "#FFFFFF", "end"))
        out.append(f'<path d="M{x+7} {y+s-17} L{x+7} {y+s-7} L{x+15} {y+s-12} Z" fill="#FFFFFF"/>')
    if badge == "live":
        out.append(f'<circle cx="{x+14}" cy="{y+14}" r="7" fill="none" stroke="#FFFFFF" stroke-width="1.6"/><circle cx="{x+14}" cy="{y+14}" r="2.5" fill="#FFFFFF"/>')
    if badge == "edit":
        out.append(rect(x + 6, y + 6, 34, 16, "#00000055", 8) + text(x + 23, y + 18, "调色", 10, 600, "#FFFFFF", "middle"))
    if selected is not None:
        if selected:
            out.append(rect(x, y, s, s, "none", 4, f'stroke="{ORANGE}" stroke-width="3"'))
            out.append(f'<circle cx="{x+s-14}" cy="{y+s-14}" r="10" fill="{ORANGE}" stroke="#FFFFFF" stroke-width="2"/>')
            out.append(f'<path d="M{x+s-19} {y+s-14} L{x+s-15} {y+s-10} L{x+s-9} {y+s-18}" stroke="#FFFFFF" stroke-width="2" fill="none" stroke-linecap="round"/>')
        else:
            out.append(f'<circle cx="{x+s-14}" cy="{y+s-14}" r="10" fill="#00000030" stroke="#FFFFFF" stroke-width="1.8"/>')
    return "".join(out)


def grid(start_y, rows, selecting=False, sel=()):
    s, gap = 128, 3
    out = []
    badges = {1: "live", 4: "video", 6: "edit", 8: "video", 10: "live", 13: "video"}
    for r in range(rows):
        for c in range(3):
            i = r * 3 + c
            out.append(thumb(i, c * (s + gap) - 1, start_y + r * (s + gap), s, badges.get(i),
                             (i in sel) if selecting else None))
    return "".join(out)


# ---------- 2. Album ----------
def album():
    b = [text(20, 96, "相簿", 32, 700), text(370, 96, "选择", 16, 600, ORANGE, "end")]
    b.append(text(20, 120, "Samsung T7 · 12,262 项", 13, 400, SUB))
    b.append(rect(20, 134, 350, 32, "#ECE6E0", 9) + rect(22, 136, 114, 28, CARD, 7))
    for i, l in enumerate(["全部", "照片", "视频"]):
        b.append(text(79 + i * 117, 155, l, 13, 600 if i == 0 else 500, INK, "middle"))
    b.append(text(20, 196, "2026 年 12 月", 17, 700) + text(370, 196, "48 项", 13, 400, SUB, "end"))
    b.append(grid(208, 3))
    b.append(text(20, 620, "2026 年 11 月", 17, 700) + text(370, 620, "211 项", 13, 400, SUB, "end"))
    b.append(grid(632, 1))
    b.append(tab_bar(1))
    return screen("".join(b))


# ---------- 3. Select mode ----------
def selecting():
    b = [text(20, 96, "已选 4 项", 28, 700), text(370, 96, "取消", 16, 600, ORANGE, "end")]
    b.append(text(20, 120, "长按拖动可以连续选", 13, 400, SUB))
    b.append(text(20, 160, "2026 年 12 月", 17, 700))
    b.append(grid(172, 4, True, {0, 2, 4, 7}))
    b.append(rect(0, 700, W, 144, "#FFFFFFF5") + rect(0, 700, W, 0.5, "#E5DED7"))
    b.append(rect(16, 714, 358, 50, "url(#og)", 25) + text(195, 745, "↩  恢复到手机相簿", 16, 700, "#FFFFFF", "middle"))
    for i, l in enumerate(["复制一份", "分享", "存到文件"]):
        b.append(text(72 + i * 123, 796, l, 14, 600, ORANGE, "middle"))
    b.append(rect(128, 830, 134, 5, INK, 2.5))
    return screen("".join(b))


# ---------- 4. Viewer + adjust ----------
def viewer():
    b = [text(20, 84, "‹", 30, 400, "#FFFFFF"), text(195, 76, "IMG_8841.HEIC", 15, 600, "#FFFFFF", "middle"),
         text(195, 95, "2026年12月12日 18:42 · 3.1 MB", 12, 400, "#FFFFFF", "middle", 0.6), text(370, 84, "⋯", 22, 700, "#FFFFFF", "end")]
    b.append(rect(0, 112, W, 380, "url(#p1)"))
    b.append(f'<circle cx="300" cy="200" r="46" fill="#FFF3C4" opacity="0.85"/>')
    b.append('<path d="M0 420 Q100 340 200 400 T390 380 L390 492 L0 492 Z" fill="#7A3E2B" opacity="0.55"/>')
    b.append(rect(14, 126, 66, 24, "#00000066", 12) + text(47, 143, "◐ 调色", 12, 600, "#FFFFFF", "middle"))
    # presets
    for i, l in enumerate(["原图", "鲜艳", "暖", "冷", "黑白"]):
        x = 16 + i * 74
        b.append(rect(x, 508, 66, 66, f"url(#p1)", 10, 'opacity="0.9"' if i else ""))
        if i == 4:
            b.append(rect(x, 508, 66, 66, "#777777", 10, 'opacity="0.75"'))
        if i == 1:
            b.append(rect(x, 508, 66, 66, "none", 10, f'stroke="{ORANGE}" stroke-width="3"'))
        b.append(text(x + 33, 592, l, 12, 600 if i == 1 else 400, ORANGE if i == 1 else "#FFFFFF", "middle"))
    # sliders
    for i, (l, v) in enumerate([("亮度", 0.55), ("对比", 0.62), ("饱和", 0.74), ("色温", 0.4)]):
        y = 622 + i * 34
        b.append(text(20, y + 5, l, 13, 500, "#FFFFFF", "start", 0.85))
        b.append(rect(68, y, 250, 4, "#FFFFFF33", 2) + rect(68, y, 250 * v, 4, ORANGE, 2))
        b.append(f'<circle cx="{68 + 250 * v}" cy="{y + 2}" r="9" fill="#FFFFFF"/>')
        b.append(text(370, y + 5, f"{int((v - 0.5) * 200):+d}", 12, 500, "#FFFFFF", "end", 0.7))
    b.append(rect(16, 764, 170, 46, "#FFFFFF1F", 23) + text(101, 793, "重置", 15, 600, "#FFFFFF", "middle"))
    b.append(rect(204, 764, 170, 46, "url(#og)", 23) + text(289, 793, "另存新档", 15, 700, "#FFFFFF", "middle"))
    b.append(rect(128, 830, 134, 5, "#FFFFFF", 2.5))
    return screen("".join(b), dark=True)


if __name__ == "__main__":
    out = HERE / "svg"
    out.mkdir(exist_ok=True)
    for name, fn in [("1-backup", backup), ("2-album", album), ("3-select", selecting), ("4-viewer-adjust", viewer)]:
        (out / f"{name}.svg").write_text(fn(), encoding="utf-8")
        print("wrote", name)
