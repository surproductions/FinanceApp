"""Draws the app icon: the glide path down to a runway, with the sun above. Needs Pillow."""
import sys
from PIL import Image, ImageDraw, ImageFilter

S = 2048

def mix(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))

def sky(stops):
    image = Image.new("RGB", (1, S))
    for y in range(S):
        t = y / (S - 1)
        for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
            if t <= p1:
                image.putpixel((0, y), mix(c0, c1, (t - p0) / (p1 - p0)))
                break
    return image.resize((S, S))

def curve(p0, p1, p2, p3, n=400):
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        yield tuple(u**3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t**3 * d for a, b, c, d in zip(p0, p1, p2, p3))

def draw(stops, path):
    image = sky(stops)
    sun = (1410, 720)
    glow = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow).ellipse([sun[0] - 420, sun[1] - 420, sun[0] + 420, sun[1] + 420], fill=105)
    glow = glow.filter(ImageFilter.GaussianBlur(150))
    image.paste((255, 214, 130), (0, 0), glow)
    d = ImageDraw.Draw(image)
    d.ellipse([sun[0] - 200, sun[1] - 200, sun[0] + 200, sun[1] + 200], fill=(255, 218, 120))
    # The path: a solid descent that levels out on the runway.
    r = 58
    for x, y in curve((330, 560), (640, 660), (840, 1440), (1290, 1440), 1500):
        d.ellipse([x - r, y - r, x + r, y + r], fill="white")
    for x in (1500, 1710):
        d.ellipse([x - r, 1440 - r, x + r, 1440 + r], fill="white")
    image.resize((1024, 1024), Image.LANCZOS).save(path)

folder = sys.argv[1] if len(sys.argv) > 1 else "App/Assets.xcassets/AppIcon.appiconset"
draw([(0, (23, 78, 143)), (0.5, (47, 112, 180)), (0.82, (128, 160, 190)), (1, (240, 176, 122))], f"{folder}/icon.png")
draw([(0, (12, 17, 40)), (0.5, (34, 34, 78)), (0.82, (92, 54, 92)), (1, (190, 92, 78))], f"{folder}/icon-dark.png")
