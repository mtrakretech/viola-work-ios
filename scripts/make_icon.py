# Prepares assets/icon.png (1024x1024, no alpha) from viola-logo.png, plus splash images.
import os
from PIL import Image

os.makedirs("assets", exist_ok=True)
BG = (11, 11, 11)

src = Image.open("viola-logo.png").convert("RGBA")
# Square canvas, logo centred, transparent areas filled with the app background.
side = max(src.size)
sq = Image.new("RGBA", (side, side), BG + (255,))
sq.alpha_composite(src, ((side - src.width) // 2, (side - src.height) // 2))
# Logo at ~62% of the icon so it sits inside iOS's rounded corners with breathing room.
icon = Image.new("RGB", (1024, 1024), BG)
inner = 636
logo = sq.convert("RGB").resize((inner, inner), Image.LANCZOS)
icon.paste(logo, ((1024 - inner) // 2, (1024 - inner) // 2))
icon.save("assets/icon.png")

# Splash: logo at ~30% width on the dark background.
for name in ("splash.png", "splash-dark.png"):
    canvas = Image.new("RGB", (2732, 2732), BG)
    logo = sq.convert("RGB").resize((820, 820), Image.LANCZOS)
    canvas.paste(logo, ((2732 - 820) // 2, (2732 - 820) // 2))
    canvas.save(os.path.join("assets", name))
print("icon + splash ready from viola-logo.png", src.size)
