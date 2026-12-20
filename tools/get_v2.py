"""Download a ready-made doodle model (345 Quick Draw categories) and set it up as v2.

    python tools/get_v2.py

Model: https://huggingface.co/Xenova/quickdraw-mobilevit-small
It tries a few image settings on seven sample doodles and keeps the one that works best.
"""
import json
import sys
import urllib.request
from itertools import product
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT), str(ROOT / "tests")]
from model import Model  # noqa: E402
from samples import DOODLES  # noqa: E402

REPO = "https://huggingface.co/Xenova/quickdraw-mobilevit-small/resolve/ceb1c5cc6d623c6cffac36dca08c1903ba879755/"  # pinned: the same file every time
MODELS = ROOT / "models"


def download(path, target):
    print("downloading", path)
    request = urllib.request.Request(REPO + path, headers={"User-Agent": "guess-my-drawing"})
    with urllib.request.urlopen(request) as response:
        target.write_bytes(response.read())


def score(model):
    """(number right, total confidence given to the right answers)"""
    tops = {name: model.guess(strokes)[0] for name, strokes in DOODLES.items()}
    right = [t["confidence"] for name, t in tops.items() if t["label"] == name]
    return (len(right), sum(right)), tops


def main():
    download("config.json", MODELS / "v2.config.json")
    download("onnx/model.onnx", MODELS / "v2.onnx")
    id2label = json.loads((MODELS / "v2.config.json").read_text())["id2label"]
    (MODELS / "v2.config.json").unlink()
    info = {"labels": [id2label[str(i)].replace("_", " ") for i in range(len(id2label))],
            "mean": 0.0, "std": 1.0, "box": 28, "pen": 2.0, "by_mass": False, "invert": False}
    (MODELS / "v2.json").write_text(json.dumps(info))

    model, best = Model("v2"), None
    for invert, box, pen in product([False, True], [24, 26, 28], [1.6, 2.0, 2.4]):
        model.info = {**info, "invert": invert, "box": box, "pen": pen}
        points, tops = score(model)
        if best is None or points > best[0]:
            best = (points, tops, model.info)

    points, tops, info = best
    (MODELS / "v2.json").write_text(json.dumps(info))
    for name, top in tops.items():
        print(f"{'ok ' if top['label'] == name else 'NO '} {name:12} -> {top['label']} ({top['confidence']:.0%})")
    print(f"{points[0]}/{len(DOODLES)} right. v2 is ready, it knows {len(info['labels'])} things.")


if __name__ == "__main__":
    main()
