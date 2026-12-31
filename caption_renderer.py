"""Generate a small transparent text overlay from user-provided text."""

from PIL import Image, ImageDraw, ImageFont
from pathlib import Path
import sys

text = Path(sys.argv[1]).read_text()
output = sys.argv[2]
explicit = sys.argv[3] if len(sys.argv) > 3 else ""
options = [
    explicit,
    "/System/Library/Fonts/HelveticaNeue.ttc",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
]
font = next((x for x in options if x and Path(x).is_file()), None)
f = ImageFont.truetype(font, 21) if font else ImageFont.load_default()
im = Image.new("RGBA", (1024, 576), (0, 0, 0, 0))
d = ImageDraw.Draw(im)
b = d.textbbox((0, 0), text, font=f)
x = (1024 - (b[2] - b[0])) / 2 - b[0]
y = (576 - (b[3] - b[1])) / 2 - b[1]
d.text((x, y + 1), text, font=f, fill=(0, 0, 0, 190))
d.text((x, y), text, font=f, fill=(250, 250, 250, 255))
im.save(output)
