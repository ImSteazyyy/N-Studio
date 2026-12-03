"""Makes assets/branding/preset_sample.png: the app's own logo (brush in a frame,
assets/branding/app_icon_source.png) with the white disc behind it removed, so the
preset thumbnails show a real, recognisable icon and each preset applies its own
plate and colours to it. Run: py -3.10 tool/make_preset_sample.py
"""
import os
from collections import deque

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'assets', 'branding', 'app_icon_source.png')
DST = os.path.join(HERE, '..', 'assets', 'branding', 'preset_sample.png')
SIZE = 512


def main():
    im = Image.open(SRC).convert('RGBA').resize((SIZE, SIZE), Image.LANCZOS)
    px = im.load()
    w, h = im.size

    def is_bg(x, y):
        r, g, b, a = px[x, y]
        return a < 16 or (r > 232 and g > 232 and b > 232)

    # the white disc is one region connected to the corners: flood it from the border,
    # white inside the brush and frame (not connected to the border) stays
    seen = [[False] * w for _ in range(h)]
    q = deque()
    for x in range(w):
        for y in (0, h - 1):
            q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            q.append((x, y))
    while q:
        x, y = q.popleft()
        if x < 0 or y < 0 or x >= w or y >= h or seen[y][x] or not is_bg(x, y):
            continue
        seen[y][x] = True
        px[x, y] = (255, 255, 255, 0)
        q.extend(((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)))

    # un-matte the rim: the logo only uses black and red, so the smallest channel of a
    # pixel over the white disc gives its coverage (alpha = 1 - min/255), and the true
    # colour is the pixel minus the white that shows through. No white halo is left.
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            cover = (255 - min(r, g, b)) / 255.0
            if cover < 0.08:
                px[x, y] = (0, 0, 0, 0)
                continue
            k = 1.0 - cover
            nr = max(0, min(255, round((r - 255 * k) / cover)))
            ng = max(0, min(255, round((g - 255 * k) / cover)))
            nb = max(0, min(255, round((b - 255 * k) / cover)))
            px[x, y] = (nr, ng, nb, round(255 * min(1.0, cover) * (a / 255.0)))
    # crop to the content with a small margin, square
    box = im.getbbox()
    side = max(box[2] - box[0], box[3] - box[1])
    pad = int(side * 0.04)
    cx, cy = (box[0] + box[2]) // 2, (box[1] + box[3]) // 2
    half = side // 2 + pad
    out = Image.new('RGBA', (half * 2, half * 2), (0, 0, 0, 0))
    out.paste(im.crop((cx - half, cy - half, cx + half, cy + half)), (0, 0))
    out = out.resize((384, 384), Image.LANCZOS)
    out.save(DST, optimize=True)
    print('wrote', os.path.normpath(DST), os.path.getsize(DST), 'bytes')


if __name__ == '__main__':
    main()
