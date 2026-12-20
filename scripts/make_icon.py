#!/usr/bin/env python3
"""Generate the 1024x1024 app icon (stdlib only, no PIL needed on CI).

Design B (chosen 2026-12-20): deep navy background with four compass
rings in a 2x2 grid, each ring a different profile color with a needle
pointing a different way.
"""
import math
import os
import struct
import zlib

S = 1024
BG = (10, 16, 48)  # deep navy

# (center_x, center_y, color, needle_angle_deg)
CENTERS = [
    (S * 0.27, S * 0.27, (0, 229, 255), -90),    # cyan, pointing up
    (S * 0.73, S * 0.27, (46, 204, 113), 0),     # green, pointing right
    (S * 0.27, S * 0.73, (255, 171, 0), -50),    # amber, pointing up-right
    (S * 0.73, S * 0.73, (255, 0, 200), 130),    # magenta, pointing down-left
]
R_OUT = 190.0       # outer ring radius
RING_W = 26.0       # outer ring width
R_IN = 158.0        # inner ring radius
RING_W_IN = 7.0     # inner ring width
NEEDLE_LEN = 128.0  # needle half-length
NEEDLE_W = 30.0     # needle half-width at center


def in_triangle(px, py, a, b, c):
    def sign(x1, y1, x2, y2, x3, y3):
        return (x1 - x3) * (y2 - y3) - (x2 - x3) * (y1 - y3)

    d1 = sign(px, py, *a, *b)
    d2 = sign(px, py, *b, *c)
    d3 = sign(px, py, *c, *a)
    neg = (d1 < 0) or (d2 < 0) or (d3 < 0)
    pos = (d1 > 0) or (d2 > 0) or (d3 > 0)
    return not (neg and pos)


def needle_triangles(cx, cy, angle_deg):
    a = math.radians(angle_deg)
    tip = (cx + math.cos(a) * NEEDLE_LEN, cy + math.sin(a) * NEEDLE_LEN)
    tail = (cx - math.cos(a) * NEEDLE_LEN, cy - math.sin(a) * NEEDLE_LEN)
    p = math.radians(angle_deg + 90)
    p1 = (cx + math.cos(p) * NEEDLE_W, cy + math.sin(p) * NEEDLE_W)
    p2 = (cx - math.cos(p) * NEEDLE_W, cy - math.sin(p) * NEEDLE_W)
    return (tip, p1, p2), (tail, p1, p2)


COMPASSES = []
for cx, cy, color, angle in CENTERS:
    front, back = needle_triangles(cx, cy, angle)
    COMPASSES.append((cx, cy, color, front, back))


def pixel(x, y):
    for cx, cy, color, front, back in COMPASSES:
        dist = math.hypot(x - cx, y - cy)
        if dist > R_OUT + RING_W:
            continue
        if abs(dist - R_OUT) <= RING_W / 2:
            return color
        if abs(dist - R_IN) <= RING_W_IN / 2:
            return color
        if in_triangle(x, y, *front) or in_triangle(x, y, *back):
            return color
    return BG


def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def main():
    raw = bytearray()
    for y in range(S):
        raw.append(0)
        for x in range(S):
            raw.extend(pixel(x, y))
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", S, S, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    out = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "BrowserHubPoC", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png",
    )
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "wb") as f:
        f.write(png)
    print("wrote", out, len(png), "bytes")


if __name__ == "__main__":
    main()
