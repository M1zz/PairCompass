# -*- coding: utf-8 -*-
"""앱 클립 카드 그림 1800x1200 — 앱 아이콘과 같은 나침반: 남색 바탕, 눈금 원, 마주보는 주황 · 하늘 화살표.
제목 · 부제는 iOS 가 카드 아래에 그린다."""
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

S, W, H = 2, 1800, 1200
TOP, BOTTOM = (30, 36, 66), (14, 17, 34)
column = Image.new("RGB", (1, H * S))
for y in range(H * S):
    t = y / (H * S - 1)
    column.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)))
card = column.resize((W * S, H * S)).convert("RGBA")
cx, cy, r = W / 2 * S, H / 2 * S, 430 * S

# 가운데 따뜻한 빛
glow = Image.new("RGBA", card.size, (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([cx - 170 * S, cy - 170 * S, cx + 170 * S, cy + 170 * S], fill=(255, 190, 120, 90))
card.alpha_composite(glow.filter(ImageFilter.GaussianBlur(90 * S)))

d = ImageDraw.Draw(card)
d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(120, 130, 160, 150), width=5 * S)
for i in range(60):
    a = math.radians(i * 6)
    long = i % 15 == 0
    inner = r - (44 if long else 22) * S
    d.line([(cx + inner * math.sin(a), cy - inner * math.cos(a)), (cx + (r - 8 * S) * math.sin(a), cy - (r - 8 * S) * math.cos(a))],
           fill=(150, 158, 185, 200 if long else 110), width=(7 if long else 4) * S)


def arrow(tip, angle, color):
    """tip 에서 끝나고 angle(도, 화살 방향) 쪽을 향하는 굵은 화살표."""
    a = math.radians(angle)
    ux, uy = math.cos(a), math.sin(a)
    px, py = -uy, ux
    head, half, shaft, body = 140 * S, 105 * S, 44 * S, 160 * S
    tx, ty = tip
    bx, by = tx - ux * head, ty - uy * head
    ex, ey = bx - ux * body, by - uy * body
    d.polygon([(tx, ty), (bx + px * half, by + py * half), (bx - px * half, by - py * half)], fill=color)
    d.polygon([(bx + px * shaft, by + py * shaft), (ex + px * shaft, ey + py * shaft),
               (ex - px * shaft, ey - py * shaft), (bx - px * shaft, by - py * shaft)], fill=color)


gap = 40 * S
arrow((cx - gap, cy + gap), -45, (255, 159, 40, 255))   # 주황: 왼쪽 아래 → 가운데
arrow((cx + gap, cy - gap), 135, (74, 168, 255, 255))   # 하늘: 오른쪽 위 → 가운데
card.convert("RGB").resize((W, H), Image.LANCZOS).save(Path(__file__).with_name("card.png"))
