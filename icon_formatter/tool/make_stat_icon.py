"""Makes the white-on-transparent notification icon (res/drawable-*/ic_stat_n.png) from
assets/branding/preset_sample.png (the app logo on a transparent background).
Android uses only the alpha of a status-bar icon, so the colours do not matter: the
brush in its frame becomes a white silhouette instead of the solid disc the launcher
icon turns into. Run: py -3.10 tool/make_stat_icon.py
"""
import os

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'assets', 'branding', 'preset_sample.png')
RES = os.path.join(HERE, '..', 'android', 'app', 'src', 'main', 'res')
SIZES = {'mdpi': 24, 'hdpi': 36, 'xhdpi': 48, 'xxhdpi': 72, 'xxxhdpi': 96}


def main():
    logo = Image.open(SRC).convert('RGBA')
    alpha = logo.split()[3]
    for name, px in SIZES.items():
        inner = round(px * 20 / 24)  # 2 dp of air on each side, as the platform icons have
        a = alpha.resize((inner, inner), Image.LANCZOS)
        canvas = Image.new('RGBA', (px, px), (255, 255, 255, 0))
        white = Image.new('RGBA', (inner, inner), (255, 255, 255, 255))
        white.putalpha(a)
        canvas.alpha_composite(white, ((px - inner) // 2, (px - inner) // 2))
        out = os.path.join(RES, 'drawable-' + name)
        os.makedirs(out, exist_ok=True)
        canvas.save(os.path.join(out, 'ic_stat_n.png'), optimize=True)
        print('wrote', name, px)


if __name__ == '__main__':
    main()
