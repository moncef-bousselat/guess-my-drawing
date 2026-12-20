# Guess my drawing

Draw on your phone, a neural network guesses what it is.

- **v1** is a student project from 2022: a small CNN trained on MNIST (98.4% on the test set, see the
  original notebook). It only knows the digits 0 to 9. Draw a cat and it will still answer with a digit.
- **v2** is a ready-made model that knows 345 doodles ([Xenova/quickdraw-mobilevit-small](https://huggingface.co/Xenova/quickdraw-mobilevit-small),
  trained on Quick, Draw! data). It does not know digits. `tools/get_v2.py` downloads it.

| File | Role |
|---|---|
| `preprocess.py` | Turns pen strokes into the 28x28 image the model expects |
| `model.py` | Loads a model version and makes a guess |
| `app.py` | API and pages: `/` to draw, `/live` for the QR code and the live accuracy |
| `config.json` | Which model version is live |
| `tools/get_v2.py` | Downloads v2 and checks it on seven sample doodles |
| `tools/export_v1.py` | Converts the original PyTorch weights to ONNX (needs `torch` and `onnx`) |
| `tests/` | Includes the quality gate: a model that fails on its own labels is refused |

## Run it on your laptop

    docker build -t guess-my-drawing .
    docker run --rm -p 8000:8000 guess-my-drawing

Open http://localhost:8000 and http://localhost:8000/live

The QR code on `/live` contains the address you opened the page with. On `localhost` a phone cannot reach
it, because there `localhost` means the phone itself. Once deployed, the same page shows a code that works.
