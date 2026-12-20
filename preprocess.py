"""Turn pen strokes into the 28x28 image the model was trained on.

Each training set has its own conventions: MNIST digits fit a 20x20 box and are centred by mass,
Quick Draw doodles fill the frame. Feed a model anything else and it sees data it never trained on.
"""
import numpy as np
from PIL import Image, ImageDraw

SCALE = 10  # draw big, then shrink, to get soft edges


def strokes_to_image(strokes, box=20, pen=2.2, by_mass=True):
    """strokes: list of lines, each a list of [x, y] between 0 and 1. Returns 28x28 floats, 0 to 1."""
    lines = [np.asarray(s, dtype=float) for s in strokes if len(s)]
    points = np.concatenate(lines)
    low, high = points.min(0), points.max(0)
    factor = (box - pen) / max((high - low).max(), 0.05)
    lines = [(line - (low + high) / 2) * factor + 14 for line in lines]

    big = Image.new("L", (28 * SCALE, 28 * SCALE), 0)
    draw = ImageDraw.Draw(big)
    r = pen * SCALE / 2
    for line in lines:
        xy = [tuple(p) for p in line * SCALE]
        if len(xy) > 1:
            draw.line(xy, fill=255, width=round(2 * r), joint="curve")
        for x, y in (xy[0], xy[-1]):
            draw.ellipse([x - r, y - r, x + r, y + r], fill=255)
    image = np.asarray(big.resize((28, 28), Image.BOX), dtype=np.float32) / 255

    if by_mass and image.sum() > 0:
        ys, xs = np.indices(image.shape)
        dy = round(13.5 - (ys * image).sum() / image.sum())
        dx = round(13.5 - (xs * image).sum() / image.sum())
        image = np.roll(image, (max(-4, min(4, dy)), max(-4, min(4, dx))), axis=(0, 1))
    return image
