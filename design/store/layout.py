"""Typeset the store listings around full, unmodified Flutter viewports."""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

play = Path("metadata/en-GB/images")
apple = Path("app-store/en-GB/screenshots")
build = Path("app/build/store")
formats = [
    (play / "phoneScreenshots", 1080, 1920, "Google Play · Phone"),
    (play / "sevenInchScreenshots", 1920, 1080, "Google Play · 7-inch"),
    (play / "tenInchScreenshots", 2560, 1440, "Google Play · 10-inch"),
    (apple / "iphone", 1320, 2868, "App Store · iPhone"),
    (apple / "ipad", 2752, 2064, "App Store · iPad"),
]
# Capture index, headline, landscape caption.
stories = [
    (1, "Fast, native", "dashboards", "Your Home Assistant\ndashboard on the wall."),
    (2, "Switch views", "in one tap", "Go straight from the\nforecast to the lights."),
    (3, "Read-only", "wall panels", "Show live readings with\ndevice controls disabled."),
    (7, "Open after", "a restart", "Bring your panel back\nwhen Android restarts."),
    (4, "Set the heat", "room by room", "Keep the living room\nwarm and bedrooms cool."),
    (5, "Skip a track", "from the wall", "Play music in the kitchen\nor adjust the volume."),
    (6, "Rooms sorted", "by floor", "Home groups your devices\nautomatically."),
]
wall = Image.open("design/store/wall.png").convert("RGB")
paper = "#fffaf0"
gold = "#ffbc62"
font_path = "/System/Library/Fonts/HelveticaNeue.ttc"


def backdrop(w, h, offset):
    # Position the oak door trim outside the text column.
    width = round(h * wall.width / wall.height)
    x = round((width - w) * offset)
    return wall.resize((width, h), Image.Resampling.LANCZOS).crop((x, 0, x + w, h))


def headline(canvas, lines, x, middle, size, limit, center=False):
    draw = ImageDraw.Draw(canvas)

    def length(line):
        return sum(font.getlength(c) for c in line) - (len(line) - 1) * tracking

    while True:
        font = ImageFont.truetype(font_path, int(size), index=1)
        tracking = font.size * 0.045
        if max(map(length, lines)) <= limit:
            break
        size -= 1
    for i, line in enumerate(lines):
        start = x - length(line) / 2 if center else x
        baseline = middle + ((i - 0.5) * 0.97 + 0.34) * font.size
        for char in line:
            draw.text((start, baseline), char, paper if i == 0 else gold, font, anchor="ls")
            start += font.getlength(char) - tracking


def caption(canvas, text, x, y, size):
    font = ImageFont.truetype(font_path, round(size))
    ImageDraw.Draw(canvas).multiline_text(
        (x, y), text, paper, font, spacing=round(size * 0.20), anchor="la"
    )


def mount(canvas, shot, cx, cy, width):
    """Frame a full screen at its original aspect ratio, with a cast wall shadow."""
    height = round(width * shot.height / shot.width)
    x, y = round(cx - width / 2), round(cy - height / 2)
    unit = min(width, height)
    rim = round(unit * (0.046 if width > height * 0.9 else 0.025))
    radius = round(unit * (0.026 if width > height * 0.9 else 0.073))
    assert x > rim and y > rim and x + width + rim < canvas.width
    assert y + height + rim < canvas.height
    draw = ImageDraw.Draw(canvas)
    bounds = (x, y, x + width - 1, y + height - 1)

    def frame(pad, dx=0, dy=0):
        return (x - pad + dx, y - pad + dy, bounds[2] + pad + dx, bounds[3] + pad + dy)

    for shift, blur, strength in [(0.063, 0.054, 165), (0.016, 0.012, 220)]:
        shadow = Image.new("L", canvas.size)
        ImageDraw.Draw(shadow).rounded_rectangle(
            frame(rim, -round(unit * shift * 0.6), round(unit * shift)), radius + rim, strength
        )
        canvas.paste("#000508", (0, 0, *canvas.size), shadow.filter(ImageFilter.GaussianBlur(unit * blur)))
    for inset, colour in [(0, "#c2b9a5"), (0.003, "#42413f"), (0.009, "#080909")]:
        pad = rim - round(unit * inset)
        draw.rounded_rectangle(frame(pad), radius + pad, colour)
    mask = Image.new("L", (width, height))
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, width - 1, height - 1), radius, 255)
    canvas.paste(shot.resize((width, height), Image.Resampling.LANCZOS), (x, y), mask)


def banner():
    canvas = backdrop(2048, 1000, 0)
    headline(canvas, ("Built for", "wall panels."), 130, 430, 135, 680)
    caption(canvas, "Fast, native dashboards\nfor Home Assistant", 134, 606, 54)
    mount(canvas, Image.open(build / "android-wide-1.png"), 1322, 500, 802)
    canvas.save("design/featureGraphic.png")
    canvas.resize((1024, 500), Image.Resampling.LANCZOS).save(play / "featureGraphic.png")
    return canvas


def speed_cover(w, h):
    """Use the benchmark layout so the number is tied to the six visible values."""
    wide = w > h
    canvas = backdrop(w, h, 0 if wide else 0.53)
    draw = ImageDraw.Draw(canvas)
    source = Image.open(build / "android-speed.png")

    def line(text, top, size, colour=paper):
        font = ImageFont.truetype(font_path, round(size * w), index=1)
        width = font.getlength(text)
        x = w * 0.05 if wide else (w - width) / 2
        assert x + width < w * (0.50 if wide else 0.97), text
        draw.text((x, h * top), text, colour, font, anchor="lt")

    if wide:
        mount(canvas, source, w * 0.727, h * 0.50, round(w * 0.39))
        line("2-second", 0.254, 0.098, gold)
        line("startup", 0.422, 0.098)
        line("Built for wall panels", 0.667, 0.042)
    else:
        mount(canvas, source, w * 0.50, h * 0.543, round(w * 0.86))
        line("2-second", 0.045, 0.186, gold)
        line("startup", 0.146, 0.186)
        line("Built for wall panels", 0.884, 0.09)
    return canvas


def gallery(dest, w, h):
    dest.mkdir(parents=True, exist_ok=True)
    platform = "ios" if apple in dest.parents else "android"
    wide = w > h
    items = [s for s in stories if platform == "android" or s[0] != 7]
    cover = platform == "android"
    if cover:
        speed_cover(w, h).save(dest / "1.png")
    for number, (index, a, b, detail) in enumerate(items, 2 if cover else 1):
        form = "wide" if wide else "phone"
        source = Image.open(build / f"{platform}-{form}-{index}.png")
        if wide and platform == "android":
            canvas = backdrop(w, h, 0)
            headline(canvas, (a, b), w * 0.041, h * 0.41, w * 0.062, w * 0.32)
            caption(canvas, detail, w * 0.043, h * 0.572, w * 0.025)
            mount(canvas, source, w * 0.675, h * 0.5, round(w * 0.53))
        else:
            # Alternate the light and shadow of the same wall across the gallery.
            position = {1: 0.60, 2: 0.25, 3: 0.52, 4: 0.30, 5: 0.55, 6: 0.12, 7: 0.43}
            canvas = backdrop(w, h, 0.82 if wide else position[index])
            if wide:
                a, b = ("Fast dashboards", "for the wall") if index == 1 else (a, b)
                headline(canvas, (a, b), w * 0.083, h * 0.143, w * 0.077, w * 0.77)
                width = min(w * 0.826, h * 0.639 * source.width / source.height)
                mount(canvas, source, w * 0.5, h * 0.605, round(width))
            else:
                if index == 1 and platform == "ios":
                    a, b = "Quick to open.", "Quick to switch."
                if index == 2 and platform == "ios":
                    a, b = "Lights on.", "Blinds down."
                if index == 5:
                    a, b = "Control", "your music"
                headline(canvas, (a, b), w * 0.50, h * 0.122, w * 0.142, w * 0.85, True)
                width = min(w * 0.896, h * 0.722 * source.width / source.height)
                mount(canvas, source, w * 0.5, h * 0.602, round(width))
        canvas.save(dest / f"{number}.png")
    assert len(list(dest.glob("*.png"))) == len(items) + int(cover)


def preview():
    sheet = Image.new("RGB", (2520, 4000), "#e8e7e1")
    draw = ImageDraw.Draw(sheet)
    label = ImageFont.truetype(font_path, 38, index=1)
    sheet.paste(banner().resize((1300, 635)), (610, 42))
    y = 700
    for folder, w, h, name in formats:
        gallery(folder, w, h)
        draw.text((48, y + 22), name, "#042835", font=label)
        y += 86
        files = sorted(folder.glob("*.png"))
        width = 2444 // len(files) - 18
        height = round(h * width / w)
        for i, file in enumerate(files):
            with Image.open(file) as shot:
                assert shot.size == (w, h) and shot.mode == "RGB", file
                sheet.paste(shot.resize((width, height)), (48 + i * (width + 18), y))
        y += height + 12
    sheet.crop((0, 0, sheet.width, y + 28)).save("design/store/preview.jpg", quality=94)


if __name__ == "__main__":
    preview()
