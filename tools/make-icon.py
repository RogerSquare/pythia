#!/usr/bin/env python3
"""Draws Pythia's app icon and writes the three visionOS layers into the asset catalog.

The picture: three wisps of vapour rising to a single point of sight, after the Attic cup that
shows the Pythia on her tripod. The Pythia breathed the vapours at Delphi and saw.

    python tools/make-icon.py              # writes Pythia/Assets.xcassets/AppIcon.solidimagestack
    python tools/make-icon.py preview.png  # also writes the layers flattened, to look at

Three looks, chosen by LOOK below:

    vapour  the wisps as lit glass on a sea ground, teal into deep blue (the owner's pick,
            2026-12-27, from four concepts: "more vision os looking ... better color selection")
    ring    flat gold on flat black inside a thin gold ring, after the cup's border (the first icon)
    metal   gradient gold on a brushed black metal plate lit from above, no ring

How each stays a visionOS icon: one opaque layer behind, the mark on two clear layers in front.
No shadow or glass highlight is drawn in: visionOS adds the depth between the layers, the
highlight and the round crop itself. In 'vapour' the two outer wisps are a little clear, so the
ground shows through them and they sit behind the centre one; the light on the ground is part
of the back layer and stays put when the front layers shift. Pythia Host's icons are drawn from
the same numbers (scripts/fork/make-icons.py in its repository): change both together.

Needs Pillow. Re-run after changing the drawing; the PNGs are committed.
"""
import json
import math
import os
import random
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

WORK = 4096   # draw big, shrink for smooth edges
OUT = 1024    # visionOS layers are 1024 x 1024 (512 pt @2x)
UNIT = WORK / 1024.0   # the drawing below is in a 1024 box
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
STACK = os.path.join(ROOT, 'Pythia', 'Assets.xcassets', 'AppIcon.solidimagestack')

LOOK = 'vapour'           # 'vapour', 'ring' or 'metal', as described above

# The 'vapour' look. The ground, from its top left to its bottom right; then two lights on it.
SEA = ((0.00, (60, 214, 200)), (0.45, (28, 142, 214)), (1.00, (24, 62, 156)))
SEA_ANGLE = 70            # degrees: 90 runs straight down, 0 straight across
SEA_LIGHT = ((0.5, 0.2), (0.7, 0.55), (190, 255, 240), 0.45)    # centre, reach, colour, strength
SEA_DEEP = ((0.5, 1.0), (0.9, 0.5), (16, 30, 110), 0.55)
# The wisps, lit from above: top colour, foot colour, how solid, and the light along their middle.
OUTER_GLASS = ((236, 255, 252), (150, 226, 255), 0.62, 0.35)
CENTRE_GLASS = ((255, 255, 255), (214, 244, 255), 0.94, 0.60)

# The 'ring' look: two flat colours and a ring.
FLAT_GOLD = (229, 166, 74)
FLAT_BLACK = (14, 13, 12)
RING_RADIUS = 432         # to the middle of the line, in the 1024 box
RING_WIDTH = 16

# The 'metal' look. Gold, from the lit top of the mark to its foot. Position 0..1, then the colour.
GOLD = ((0.00, (255, 229, 148)),
        (0.22, (244, 200, 98)),
        (0.55, (222, 164, 58)),
        (0.82, (186, 124, 34)),
        (1.00, (150, 94, 22)))
GOLD_LEAN = 0.22          # how far the light comes from the left: 0 is straight down the mark
RIDGE = 0.42              # strength of the lighter line along the middle of each wisp; 0 for none
OUTER_SHADE = 0.90        # the two outer wisps sit further back, so a touch darker

# Black metal: a brushed plate, lit from above the middle and falling away to the rim.
METAL = (74, 72, 68)      # the plate where the light is strongest
GRAIN = 0.42              # how strongly the brushing shows; 0 is a smooth plate
RIM = 0.06                # how much of the light is left at the rim
LIGHT_CENTRE = (0.5, 0.36)
LIGHT_REACH = (0.66, 0.80)   # across and down, as a share of the icon: taller than wide

STROKE = 58
SCALE = 1.12             # the mark is drawn a little larger than first sketched, to carry at home-view size
ORIGIN = (512, 532)      # the middle of the mark as drawn; SCALE moves it to the middle of the icon
# Each wisp is one cubic curve: start, two control points, end.
LEFT = ((392, 770), (312, 660), (472, 580), (392, 470))
CENTRE = ((512, 800), (422, 660), (602, 540), (512, 400))
RIGHT = ((632, 770), (552, 660), (712, 580), (632, 470))
DOT = ((512, 282), 46)


def place(point):
    """A point of the drawing, scaled about the mark's middle and centred, in 1024-box units."""
    return (point[0] - ORIGIN[0]) * SCALE + 512, (point[1] - ORIGIN[1]) * SCALE + 512


MARK_TOP = place((0, DOT[0][1] - DOT[1]))[1]
MARK_FOOT = place((0, CENTRE[0][1] + STROKE / 2))[1]


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def ramp(stops, t):
    t = min(1.0, max(0.0, t))
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        if t <= p1:
            return mix(c0, c1, (t - p0) / (p1 - p0))
    return stops[-1][1]


def shape(curves, dot=None, width=1.0):
    """The given wisps as a mask. Stamped as overlapping discs: PIL's wide polylines notch at joints."""
    img = Image.new('L', (WORK, WORK), 0)
    draw = ImageDraw.Draw(img)
    r = STROKE / 2 * SCALE * width * UNIT
    steps = 1500
    for curve in curves:
        (x0, y0), (x1, y1), (x2, y2), (x3, y3) = [place(p) for p in curve]
        for i in range(steps + 1):
            t = i / steps
            a, b, c, d = (1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t ** 2, t ** 3
            x = (a * x0 + b * x1 + c * x2 + d * x3) * UNIT
            y = (a * y0 + b * y1 + c * y2 + d * y3) * UNIT
            draw.ellipse((x - r, y - r, x + r, y + r), fill=255)
    if dot:
        (cx, cy), r = place(dot[0]), dot[1] * SCALE * width * UNIT
        draw.ellipse((cx * UNIT - r, cy * UNIT - r, cx * UNIT + r, cy * UNIT + r), fill=255)
    return img.resize((OUT, OUT), Image.LANCZOS)


def gold(shade=1.0, lift=0.0):
    """The gold as a full square: light at the mark's top, deep at its foot. lift moves it lighter."""
    span = MARK_FOOT - MARK_TOP
    lean = [(x - 512) * GOLD_LEAN for x in range(OUT)]
    data = bytearray()
    for y in range(OUT):
        base = y - MARK_TOP - lift * span
        data.extend(min(255, max(0, int((base + l) * 255.0 / span))) for l in lean)
    place_on_ramp = Image.frombytes('L', (OUT, OUT), bytes(data))
    tables = [[round(ramp(GOLD, i / 255.0)[c] * shade) for i in range(256)] for c in range(3)]
    return Image.merge('RGB', [place_on_ramp.point(table) for table in tables])


def straight(stops, angle=90.0):
    """A gradient straight across the square: 90 runs top to bottom, 45 from the top left."""
    small = 256
    img = Image.new('RGB', (small, small))
    px = img.load()
    ca, sa = math.cos(math.radians(angle)), math.sin(math.radians(angle))
    span = abs(ca) + abs(sa)
    for y in range(small):
        for x in range(small):
            t = ((x / (small - 1) - 0.5) * ca + (y / (small - 1) - 0.5) * sa) / span + 0.5
            px[x, y] = tuple(round(v) for v in ramp(stops, t))
    return img.resize((OUT, OUT), Image.BICUBIC)


def soft_light(centre, reach, colour, strength):
    """A soft round light as a clear layer: full at its centre, gone at its reach."""
    small = 256
    alpha = Image.new('L', (small, small))
    px = alpha.load()
    for y in range(small):
        for x in range(small):
            d = math.hypot((x / small - centre[0]) / reach[0], (y / small - centre[1]) / reach[1])
            t = max(0.0, 1.0 - d)
            px[x, y] = round(255 * strength * t * t * (3 - 2 * t))
    layer = Image.new('RGBA', (OUT, OUT), colour + (255,))
    layer.putalpha(alpha.resize((OUT, OUT), Image.BICUBIC))
    return layer


def glass_layer(curves, dot, glass):
    """Wisps as lit glass: light at the top, a little colour at the foot, a lighter line along the middle."""
    top, foot, solid, line = glass
    mask = shape(curves, dot)
    layer = straight(((0, top), (1, foot)), 90).convert('RGBA')
    layer.putalpha(mask.point(lambda v: round(v * solid)))
    core = shape(curves, dot, width=0.30).filter(ImageFilter.GaussianBlur(OUT * 0.010))
    core = ImageChops.multiply(core, mask).point(lambda v: round(v * line))
    ridge = Image.new('RGBA', (OUT, OUT), (255, 255, 255, 255))
    ridge.putalpha(core)
    layer.alpha_composite(ridge)
    return layer


def sea_back():
    """The sea ground with its two lights. Opaque, edge to edge."""
    back = straight(SEA, SEA_ANGLE).convert('RGBA')
    back.alpha_composite(soft_light(*SEA_LIGHT))
    back.alpha_composite(soft_light(*SEA_DEEP))
    return back.convert('RGB')


def gold_layer(curves, dot=None, shade=1.0):
    """Wisps filled with the gold. Hard edges; clear everywhere else."""
    mask = shape(curves, dot)
    if LOOK == 'ring':
        layer = Image.new('RGBA', (OUT, OUT), FLAT_GOLD + (255,))
        layer.putalpha(mask)
        return layer
    fill = gold(shade)
    if RIDGE > 0:
        # A lighter line along the middle of each wisp, as on a rounded bar of metal.
        core = shape(curves, dot, width=0.34).filter(ImageFilter.GaussianBlur(OUT * 0.011))
        core = ImageChops.multiply(core, mask).point(lambda v: round(v * RIDGE))
        fill = Image.composite(gold(shade, lift=0.30), fill, core)
    layer = fill.convert('RGBA')
    layer.putalpha(mask)
    return layer


def brushing():
    """Fine horizontal brushing as greys around the middle: long streaks of three thicknesses."""
    rng = random.Random(7)          # fixed, so the PNG only changes when the drawing does

    def streaks(across, down):
        noise = Image.frombytes('L', (across, down), rng.randbytes(across * down))
        return noise.resize((OUT, OUT), Image.BICUBIC)

    grain = Image.blend(streaks(6, OUT), streaks(28, OUT // 2), 0.5)
    return Image.blend(grain, streaks(90, OUT // 4), 0.3)


def light():
    """Where the light falls on the plate: strongest above the middle, least at the rim."""
    small = 256
    img = Image.new('L', (small, small))
    px = img.load()
    for y in range(small):
        for x in range(small):
            d = math.hypot((x / small - LIGHT_CENTRE[0]) / LIGHT_REACH[0],
                           (y / small - LIGHT_CENTRE[1]) / LIGHT_REACH[1])
            t = min(1.0, d)
            t = t * t * (3 - 2 * t)                       # ease in and out
            px[x, y] = round(255 * (RIM + (1 - RIM) * (1 - t)))
    return img.resize((OUT, OUT), Image.BICUBIC)


def ringed_back():
    """Flat black with the thin gold ring. Opaque, edge to edge."""
    img = Image.new('RGB', (WORK, WORK), FLAT_BLACK)
    draw = ImageDraw.Draw(img)
    for radius, colour in ((RING_RADIUS + RING_WIDTH / 2, FLAT_GOLD), (RING_RADIUS - RING_WIDTH / 2, FLAT_BLACK)):
        r = radius * UNIT
        draw.ellipse((WORK / 2 - r, WORK / 2 - r, WORK / 2 + r, WORK / 2 + r), fill=colour)
    return img.resize((OUT, OUT), Image.LANCZOS)


def back_layer():
    """The layer behind: the sea, the ringed black, or brushed black metal with depth."""
    if LOOK == 'vapour':
        return sea_back()
    if LOOK == 'ring':
        return ringed_back()
    grain = brushing()
    plate = Image.merge('RGB', [
        grain.point([max(0, min(255, round(METAL[c] * (1 + GRAIN * (v - 128) / 128.0)))) for v in range(256)])
        for c in range(3)])
    lit = light()
    return ImageChops.multiply(plate, Image.merge('RGB', (lit, lit, lit)))


def middle_layer():
    """The two outer wisps."""
    if LOOK == 'vapour':
        return glass_layer((LEFT, RIGHT), None, OUTER_GLASS)
    return gold_layer((LEFT, RIGHT), shade=OUTER_SHADE)


def front_layer():
    """The centre wisp and the point it rises to."""
    if LOOK == 'vapour':
        return glass_layer((CENTRE,), DOT, CENTRE_GLASS)
    return gold_layer((CENTRE,), DOT)


def write_json(path, value):
    with open(path, 'w', newline='\n') as f:
        json.dump(value, f, indent=2)
        f.write('\n')


def flatten(front, middle, back):
    """The three layers as visionOS shows them at rest: stacked and cropped to a circle."""
    flat = back.convert('RGBA')
    flat.alpha_composite(middle)
    flat.alpha_composite(front)
    mask = Image.new('L', (OUT * 4, OUT * 4), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, OUT * 4, OUT * 4), fill=255)
    flat.putalpha(mask.resize((OUT, OUT), Image.LANCZOS))
    return flat


def main():
    info = {'author': 'xcode', 'version': 1}
    layers = (('Front', front_layer()), ('Middle', middle_layer()), ('Back', back_layer()))
    os.makedirs(STACK, exist_ok=True)
    write_json(os.path.join(STACK, '..', 'Contents.json'), {'info': info})
    write_json(os.path.join(STACK, 'Contents.json'),
               {'info': info, 'layers': [{'filename': name + '.solidimagestacklayer'} for name, _ in layers]})
    for name, image in layers:
        layer = os.path.join(STACK, name + '.solidimagestacklayer')
        imageset = os.path.join(layer, 'Content.imageset')
        os.makedirs(imageset, exist_ok=True)
        filename = 'icon-' + name.lower() + '.png'
        image.save(os.path.join(imageset, filename))
        write_json(os.path.join(layer, 'Contents.json'), {'info': info})
        write_json(os.path.join(imageset, 'Contents.json'),
                   {'images': [{'filename': filename, 'idiom': 'vision', 'scale': '2x'}], 'info': info})

    if len(sys.argv) > 1:
        flatten(layers[0][1], layers[1][1], layers[2][1]).save(sys.argv[1])
    print('wrote', os.path.normpath(STACK))


if __name__ == '__main__':
    main()
