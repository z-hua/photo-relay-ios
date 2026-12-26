# -*- coding: utf-8 -*-
"""生成 iOS App 图标（纯标准库，无 Pillow 依赖）：
铺满整张方图的不透明蓝色渐变底（iOS 自动切圆角）+ 白色相片卡片 + 白色右箭头。
输出：PhotoRelay/Assets.xcassets/AppIcon.appiconset/icon-1024.png（RGB 无透明通道）
"""
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))


def lerp(a, b, t):
    return a + (b - a) * t


def in_round_rect(x, y, x0, y0, x1, y1, r):
    cx = min(max(x, x0 + r), x1 - r)
    cy = min(max(y, y0 + r), y1 - r)
    dx = x - cx
    dy = y - cy
    return dx * dx + dy * dy <= r * r


def in_tri(px, py, ax, ay, bx, by, cx, cy):
    d1 = (px - bx) * (ay - by) - (ax - bx) * (py - by)
    d2 = (px - cx) * (by - cy) - (bx - cx) * (py - cy)
    d3 = (px - ax) * (cy - ay) - (cx - ax) * (py - ay)
    neg = (d1 < 0) or (d2 < 0) or (d3 < 0)
    pos = (d1 > 0) or (d2 > 0) or (d3 > 0)
    return not (neg and pos)


def sample(u, v):
    # 全铺底（不透明）
    t = v
    r = lerp(0.29, 0.16, t)
    g = lerp(0.52, 0.36, t)
    b = lerp(1.00, 0.90, t)
    if in_round_rect(u, v, 0.17, 0.16, 0.83, 0.63, 0.06):
        r, g, b = 1.0, 1.0, 1.0
        dx = u - 0.67
        dy = v - 0.28
        if dx * dx + dy * dy <= 0.065 * 0.065:
            r, g, b = 1.0, 0.71, 0.16
        if in_tri(u, v, 0.17, 0.63, 0.42, 0.30, 0.62, 0.63):
            r, g, b = 0.18, 0.42, 1.0
        if in_tri(u, v, 0.44, 0.63, 0.64, 0.40, 0.83, 0.63):
            r, g, b = 0.44, 0.63, 1.0
    if in_round_rect(u, v, 0.20, 0.745, 0.62, 0.855, 0.03) or in_tri(u, v, 0.56, 0.69, 0.56, 0.91, 0.82, 0.80):
        r, g, b = 1.0, 1.0, 1.0
    return r, g, b


def render(S, ss=2):
    rows = []
    n = ss * ss
    for py in range(S):
        row = bytearray([0])  # filter type 0
        for px in range(S):
            ar = ag = ab = 0.0
            for sy in range(ss):
                for sx in range(ss):
                    u = (px + (sx + 0.5) / ss) / S
                    v = (py + (sy + 0.5) / ss) / S
                    r, g, b = sample(u, v)
                    ar += r
                    ag += g
                    ab += b
            row += bytes((int(round(ar / n * 255)), int(round(ag / n * 255)), int(round(ab / n * 255))))
        rows.append(bytes(row))
    raw = b''.join(rows)

    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)

    ihdr = struct.pack('>IIBBBBB', S, S, 8, 2, 0, 0, 0)  # 8-bit RGB, 无 alpha
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')


if __name__ == '__main__':
    out = os.path.join(HERE, '..', 'PhotoRelay', 'Assets.xcassets', 'AppIcon.appiconset', 'icon-1024.png')
    png = render(1024)
    with open(out, 'wb') as f:
        f.write(png)
    print('wrote', os.path.abspath(out), len(png), 'bytes')