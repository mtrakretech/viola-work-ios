# Generates placeholder app icon + splash if resources/icon.png is missing.
import os
from PIL import Image, ImageDraw, ImageFont

os.makedirs("assets", exist_ok=True)
BG, FG = (11, 11, 11), (244, 233, 190)

def font(size):
    for p in ["/System/Library/Fonts/Supplemental/Georgia Bold.ttf",
              "/System/Library/Fonts/Helvetica.ttc",
              "/Library/Fonts/Arial Bold.ttf"]:
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()

def draw(path, w, h, s):
    im = Image.new("RGB", (w, h), BG)
    d = ImageDraw.Draw(im)
    f = font(s)
    b = d.textbbox((0, 0), "V", font=f)
    d.text(((w - (b[2]-b[0]))/2 - b[0], (h - (b[3]-b[1]))/2 - b[1]), "V", fill=FG, font=f)
    im.save(path)

if not os.path.exists("assets/icon.png"):
    draw("assets/icon.png", 1024, 1024, 640)
if not os.path.exists("assets/splash.png"):
    draw("assets/splash.png", 2732, 2732, 500)
    draw("assets/splash-dark.png", 2732, 2732, 500)
print("icons ready")
