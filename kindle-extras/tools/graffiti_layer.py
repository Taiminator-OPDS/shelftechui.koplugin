# The graffiti layer for the power-off screen (art/off_graffiti_layer.png):
# only the paint, grey + alpha, at the art's 1236 x 1648. The Kindle paints
# it over its own power-off picture (bin/render.lua over).
#   FONTS=dir-with-the-fonts python3 graffiti_layer.py
# Fonts (Google Fonts): SedgwickAveDisplay-Regular, RubikSprayPaint-Regular,
# RockSalt-Regular, PermanentMarker-Regular (.ttf).
import math, random
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
random.seed(3); np.random.seed(3)
import os
G = os.environ.get("FONTS", ".") + "/"
HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 1236, 1648

def font(n, s): return ImageFont.truetype(G + n, s)

def layer(): return Image.new("L", (W, H), 0)   # coverage mask

def text_mask(txt, f, xy, angle=0, stroke=0):
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    d.text(xy, txt, font=f, fill=255, stroke_width=stroke, stroke_fill=255, anchor="mm")
    if angle: m = m.rotate(angle, center=xy, resample=Image.BICUBIC)
    return m

def spray(img, mask, tone, soft=2.2, over=0.0, drips=0, drip_len=(40, 160), drip_w=6):
    """paint `tone` through mask: soft edge, overspray speckle, drips"""
    m = mask.filter(ImageFilter.GaussianBlur(soft))
    a = np.array(m).astype(float) / 255
    if over:
        halo = np.array(mask.filter(ImageFilter.GaussianBlur(14))).astype(float) / 255
        speck = (np.random.rand(H, W) < halo * over).astype(float)
        a = np.maximum(a, speck * 0.9)
    if drips:
        dm = Image.new("L", (W, H), 0); dd = ImageDraw.Draw(dm)
        ys, xs = np.nonzero(np.array(mask) > 128)
        if len(xs):
            for _ in range(drips):
                i = random.randrange(len(xs))
                x, y = xs[i], ys[i]
                # (from the shape's lower edge in that column)
                col = ys[xs == x]; y = col.max()
                L = random.randint(*drip_len); w = random.randint(max(2, drip_w - 3), drip_w)
                dd.rectangle([x - w // 2, y, x + w // 2, y + L], fill=255)
                dd.ellipse([x - w // 2 - 2, y + L - w // 2, x + w // 2 + 2, y + L + w], fill=255)
        da = np.array(dm.filter(ImageFilter.GaussianBlur(1))).astype(float) / 255
        a = np.maximum(a, da)
    arr = np.array(img).astype(float)
    arr = arr * (1 - a) + tone * a
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))

def bubble(img, txt, f, xy, angle, fill=235, outline=0, stroke=10, drips=8, shadow=(10, 10)):
    # (a hard shadow, the outline, the fill: bubble letters)
    sx, sy = shadow
    img = spray(img, text_mask(txt, f, (xy[0] + sx, xy[1] + sy), angle, stroke), 0, soft=1.5)
    img = spray(img, text_mask(txt, f, xy, angle, stroke), outline, soft=1.2, drips=drips, drip_w=7)
    img = spray(img, text_mask(txt, f, xy, angle, 0), fill, soft=1.0)
    return img

def line_mask(pts, w):
    m = Image.new("L", (W, H), 0); ImageDraw.Draw(m).line(pts, fill=255, width=w, joint="curve"); return m


import numpy as np
LV = np.zeros((H, W)); LA = np.zeros((H, W))
_spray = spray
def spray(img, mask, tone, soft=2.2, over=0.0, drips=0, drip_len=(40, 160), drip_w=6):
    """the same strokes, painted 'over' into the layer"""
    global LV, LA
    probe = Image.new("L", (W, H), 0)
    got = np.array(_spray(probe, mask, 255, soft, over, drips, drip_len, drip_w)).astype(float) / 255
    a = got
    na = a + LA * (1 - a)
    with np.errstate(invalid="ignore", divide="ignore"):
        LV = np.where(na > 0, (tone * a + LV * LA * (1 - a)) / na, 0)
    LA = na
    return img
def bubble(img, txt, f, xy, angle, fill=235, outline=0, stroke=10, drips=8, shadow=(10, 10)):
    sx, sy = shadow
    spray(None, text_mask(txt, f, (xy[0] + sx, xy[1] + sy), angle, stroke), 0, soft=1.5)
    spray(None, text_mask(txt, f, xy, angle, stroke), outline, soft=1.2, drips=drips, drip_w=7)
    spray(None, text_mask(txt, f, xy, angle, 0), fill, soft=1.0)
    return img
# --- C: wall ----------------------------------------------------------------
C = None
C = spray(C, text_mask("FREE", font("RubikSprayPaint-Regular.ttf", 330), (640, 820), -7), 70, soft=2.5, over=0.35, drips=14, drip_len=(60, 260), drip_w=10)
C = spray(C, text_mask("he who controls the code", font("RockSalt-Regular.ttf", 44), (620, 1000), -7), 0, soft=1)
C = spray(C, text_mask("controls his universe", font("RockSalt-Regular.ttf", 44), (650, 1070), -7), 0, soft=1)
C = bubble(C, "K", font("SedgwickAveDisplay-Regular.ttf", 260), (190, 320), -14, fill=250, stroke=8, drips=4)
C = spray(C, text_mask("<3", font("PermanentMarker-Regular.ttf", 120), (1080, 300), 15), 0, soft=1.2, drips=3, drip_w=5)
C = spray(C, text_mask("root@kindle", font("RubikSprayPaint-Regular.ttf", 72), (790, 1570), 0, stroke=6), 0, soft=1.2)
C = spray(C, text_mask("root@kindle", font("RubikSprayPaint-Regular.ttf", 72), (790, 1570), 0), 255, soft=1.2, over=0.05)


lay = Image.fromarray(np.dstack([np.clip(LV, 0, 255), np.clip(LA * 255, 0, 255)]).astype(np.uint8), "LA")
lay.save(os.path.join(HERE, "..", "stui_extras", "art", "off_graffiti_layer.png"))
