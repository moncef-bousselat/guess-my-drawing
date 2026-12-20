"""Make v0: the v1 network before any training, with random weights. The quality gate must refuse it.

    pip install onnx
    python tools/make_v0.py
"""
import shutil
from pathlib import Path

import numpy as np
import onnx
from onnx import numpy_helper

MODELS = Path(__file__).resolve().parent.parent / "models"
rng = np.random.default_rng(0)  # fixed seed: the same v0 every time

model = onnx.load(MODELS / "v1.onnx")  # same layers and labels as v1...
for weights in model.graph.initializer:  # ...but every weight replaced by noise
    shape = numpy_helper.to_array(weights).shape
    weights.CopyFrom(numpy_helper.from_array(rng.normal(0, 0.1, shape).astype(np.float32), weights.name))
onnx.save(model, MODELS / "v0.onnx")
shutil.copy(MODELS / "v1.json", MODELS / "v0.json")
print("models/v0.onnx written")
