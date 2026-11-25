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

# Splash: "Viola" wordmark centred. iOS fills the screen with this 2732 square (aspect-fill),
# so a phone only shows the middle ~1260px of width; the wordmark is 700px wide (~55% of the screen).
mark = Image.open("icons/Viola new L.png").convert("RGBA")
mark = mark.crop(mark.getbbox())
# Standalone logo for the centred launch screen (storyboard centres it on every device).
logo_only = mark.resize((1200, round(mark.height * 1200 / mark.width)), Image.LANCZOS)
logo_only.save("assets/splash-logo.png")
print("splash-logo aspect", round(logo_only.height / logo_only.width, 4))
w = 700
mark = mark.resize((w, round(mark.height * w / mark.width)), Image.LANCZOS)
for name in ("splash.png", "splash-dark.png"):
    canvas = Image.new("RGBA", (2732, 2732), BG + (255,))
    canvas.alpha_composite(mark, ((2732 - mark.width) // 2, (2732 - mark.height) // 2))
    canvas.convert("RGB").save(os.path.join("assets", name))
print("icon + splash ready from viola-logo.png", src.size)
