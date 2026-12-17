"""Turn a gizmo's .gizmate/preview.png back into its transparent page.

Gizmate draws the page's snapshot over flat NSColor(white: 0.13), #212121
(WebGizmoInstance.snapshot). Color-to-alpha against that grey gives back the
kit's translucent fills, so the picture can sit on glass over a gradient, the
way it sits on Liquid Glass in the app (RULES.md › Look, 2026-12-17).

    python3 site/scripts/uncomposite.py in.png [more.png ...] --out DIR
"""
import sys, os
import numpy as np
from PIL import Image

B = 33.0  # 0.13 * 255


def uncomposite(rgba: np.ndarray) -> np.ndarray:
    rgb, a0 = rgba[..., :3].astype(float), rgba[..., 3:4].astype(float) / 255
    # Smallest alpha per channel that explains the pixel with a colour in [0, 255].
    up = np.where(rgb > B, (rgb - B) / (255 - B), 0)
    down = np.where(rgb < B, (B - rgb) / B, 0)
    a = np.maximum(up, down).max(axis=2, keepdims=True)
    safe = np.where(a > 0, a, 1)
    color = np.clip(B + (rgb - B) / safe, 0, 255)
    out = np.concatenate([color, a * a0 * 255], axis=2)
    return np.round(out).astype(np.uint8)


def check():
    src = np.array([[[33, 33, 33, 255], [50, 50, 50, 255], [255, 255, 255, 255], [10, 132, 255, 255], [20, 20, 20, 255]]], np.uint8)
    out = uncomposite(src).astype(float)
    back = out[..., :3] * out[..., 3:4] / 255 + B * (1 - out[..., 3:4] / 255)
    assert np.abs(back - src[..., :3]).max() <= 1.5, back
    assert out[0, 0, 3] == 0 and out[0, 2, 3] == 255


if __name__ == "__main__":
    check()
    args, out = sys.argv[1:], "."
    if "--out" in args:
        i = args.index("--out"); out = args[i + 1]; args = args[:i] + args[i + 2:]
    os.makedirs(out, exist_ok=True)
    for path in args:
        img = np.array(Image.open(path).convert("RGBA"))
        Image.fromarray(uncomposite(img)).save(os.path.join(out, os.path.basename(path)))
        print("glass-ready", os.path.basename(path))
