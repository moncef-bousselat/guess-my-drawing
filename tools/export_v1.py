"""Convert the 2022 student model (PyTorch weights) to ONNX, so the server does not need PyTorch.

    python tools/export_v1.py
"""
import json

import torch
from torch import nn

model = nn.Sequential(  # same layers as main.py in digit_prediction
    nn.Conv2d(1, 10, 5), nn.MaxPool2d(2), nn.ReLU(),
    nn.Conv2d(10, 20, 5), nn.Dropout2d(), nn.MaxPool2d(2), nn.ReLU(),
    nn.Flatten(), nn.Linear(320, 50), nn.ReLU(), nn.Linear(50, 10), nn.LogSoftmax(dim=1),
)
model.load_state_dict(torch.load("models/v1.pth", weights_only=True, map_location="cpu"))
model.eval()
torch.onnx.export(model, (torch.zeros(1, 1, 28, 28),), "models/v1.onnx", dynamo=False,
                  input_names=["image"], output_names=["log_probs"], opset_version=17)
with open("models/v1.json", "w") as f:
    json.dump({"labels": [str(d) for d in range(10)], "mean": 0.1307, "std": 0.3081,
               "box": 20, "pen": 2.2, "by_mass": True, "invert": False}, f)
print("models/v1.onnx written")
