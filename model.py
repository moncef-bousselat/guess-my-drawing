import json
from pathlib import Path

import numpy as np
import onnxruntime as ort

from preprocess import strokes_to_image

ROOT = Path(__file__).parent


class Model:
    def __init__(self, version):
        self.version = version
        self.info = json.loads((ROOT / "models" / f"{version}.json").read_text())
        self.labels = self.info["labels"]
        self.session = ort.InferenceSession(str(ROOT / "models" / f"{version}.onnx"))
        self.input = self.session.get_inputs()[0].name

    def guess(self, strokes, top=3):
        info = self.info
        image = strokes_to_image(strokes, info["box"], info["pen"], info["by_mass"])
        if info["invert"]:
            image = 1 - image
        image = ((image - info["mean"]) / info["std"]).astype(np.float32)
        scores = self.session.run(None, {self.input: image[None, None]})[0][0]
        probs = np.exp(scores - scores.max())
        probs /= probs.sum()
        best = np.argsort(probs)[::-1][:top]
        return [{"label": self.labels[i], "confidence": round(float(probs[i]), 3)} for i in best]
