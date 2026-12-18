"""Small original sleeves for the fictional Home Assistant media players."""

from math import sin
from pathlib import Path

from PIL import Image, ImageDraw

output = Path("app/build/store")
output.mkdir(exist_ok=True, parents=True)
for i, colours in enumerate(
    [
        ("#f78e56", "#ffedab", "#d34428", "#69283d", "#191537"),
        ("#c1f3eb", "#ff8452", "#2dabb2", "#1a7589", "#05354e"),
        ("#29225c", "#e7d3ff", "#725abb", "#54408a", "#160f3d"),
    ]
):
    art = Image.new("RGB", (480, 480), colours[0])
    draw = ImageDraw.Draw(art)
    draw.ellipse((118, 56, 362, 300), fill=colours[1])
    for n, shade in enumerate(colours[2:]):
        edge = [
            (x, 200 + n * 78 + 50 * sin(x / 100 + i + n * 2) + 11 * sin(x / 38 + n))
            for x in range(481)
        ]
        draw.polygon([*edge, (480, 480), (0, 480)], fill=shade)
    art.save(output / f"album{i}.png")
