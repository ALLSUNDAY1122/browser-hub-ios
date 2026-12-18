#!/usr/bin/env python3
"""Generate the 1024x1024 app icon (stdlib only, no PIL needed on CI)."""
import math
import os
import struct
import zlib

S = 1024
TOP = (24, 32, 86)
BOT = (0, 140, 160)
WHITE = (255, 255, 255)
SOFT = (168, 200, 214)
CX = CY = S / 2
R = 330.0
RING_W = 46.0


def in_triangle(px, py, a, b, c):
    def sign(x1, y1, x2, y2, x3, y3):
        return (x1 - x3) * (y2 - y3) - (x2 - x3) * (y1 - y3)

    d1 = sign(px, py, *a, *b)
    d2 = sign(px, py, *b, *c)
    d3 = sign(px, py, *c, *a)
    neg = (d1 < 0) or (d2 < 0) or (d3 < 0)
    pos = (d1 > 0) or (d2 > 0) or (d3 > 0)
    return not (neg and pos)


def needle(angle_deg):
    a = math.radians(angle_deg)
    tip = (CX + math.cos(a) * (R - 90), CY + math.sin(a) * (R - 90))
    p = math.radians(angle_deg + 90)
    w = 70
    p1 = (CX + math.cos(p) * w, CY + math.sin(p) * w)
    p2 = (CX - math.cos(p) * w, CY - math.sin(p) * w)
    return tip, p1, p2


NORTH = needle(-35)
SOUTH = needle(145)


def pixel(x, y):
    t = y / S
    r = int(TOP[0] + (BOT[0] - TOP[0]) * t)
    g = int(TOP[1] + (BOT[1] - TOP[1]) * t)
    b = int(TOP[2] + (BOT[2] - TOP[2]) * t)
    dist = math.hypot(x - CX, y - CY)
    if abs(dist - R) <= RING_W / 2:
        return WHITE
    if dist <= 34:
        return WHITE
    if in_triangle(x, y, *NORTH):
        return WHITE
    if in_triangle(x, y, *SOUTH):
        return SOFT
    return (r, g, b)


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
