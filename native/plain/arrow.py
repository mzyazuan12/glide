"""Writes arrow.fig: the flat arrow of a Glide you build yourself. One unit is its height, its
tip is at 0, 0, x is to the right and y up. native/app/FigureModel.swift reads the file."""
import json, os, struct

EDGE = [(0, 0), (0, -.90), (.205, -.715), (.335, -1.0), (.475, -.935), (.35, -.655), (.62, -.63)]
INSIDE = [(.05, -.12), (.05, -.785), (.222, -.63), (.36, -.932), (.407, -.910), (.277, -.606), (.497, -.585)]
FACES = [0, 1, 2, 0, 2, 5, 0, 5, 6, 2, 3, 4, 2, 4, 5]

parts, points, faces = [], b"", b""
for number, (kind, line) in enumerate([("bezel", EDGE), ("glass", INSIDE)]):
    parts.append({"name": kind, "kind": kind, "first": len(faces) // 2, "count": len(FACES), "base": len(points) // 40, "vertices": len(line)})
    for x, y in line: points += struct.pack("<3f4h16B2e", x, y, number * .01, 0, 0, 32767, 32767, *[0] * 12, 255, 0, 0, 0, 0, 0)
    faces += struct.pack(f"<{len(FACES)}H", *FACES)
head = json.dumps({"joints": [{"name": "root", "at": [0, 0, 0], "parent": -1}], "parts": parts, "low": [0, -1, 0], "high": [.62, 0, .01]}).encode()
head += b" " * (-len(head) % 4)
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "arrow.fig"), "wb") as file:
    file.write(b"GFIG" + struct.pack("<4I", 1, len(head), len(points) // 40, len(faces) // 2) + head + points + faces)
