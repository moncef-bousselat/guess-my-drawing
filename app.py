import json
import os
from pathlib import Path
from typing import Annotated

import segno
from fastapi import FastAPI, Request
from fastapi.responses import FileResponse, Response
from pydantic import BaseModel, Field

from model import Model

ROOT = Path(__file__).parent
MODEL = Model(json.loads((ROOT / "config.json").read_text())["model"])
COMMIT = os.environ.get("GIT_SHA", "dev")  # set at build time, shows which version is live

app = FastAPI(title="Guess my drawing")
# Kept in memory on purpose: it resets on every deploy. A real app needs a database.
stats = {"right": 0, "wrong": 0}

Coordinate = Annotated[float, Field(ge=0, le=1)]
Point = Annotated[list[Coordinate], Field(min_length=2, max_length=2)]
Stroke = Annotated[list[Point], Field(min_length=1, max_length=2000)]


class Drawing(BaseModel):
    strokes: Annotated[list[Stroke], Field(min_length=1, max_length=100)]


class Feedback(BaseModel):
    right: bool


@app.post("/predict")
def predict(drawing: Drawing):
    guesses = MODEL.guess(drawing.strokes)
    return {"guesses": guesses, "version": MODEL.version}


@app.post("/feedback")
def feedback(body: Feedback):
    stats["right" if body.right else "wrong"] += 1
    return {"ok": True}


@app.get("/stats")
def get_stats():
    return {"version": MODEL.version, "commit": COMMIT, "knows": MODEL.labels, "right": stats["right"], "wrong": stats["wrong"]}


@app.get("/health")
def health():
    return {"status": "ok", "version": MODEL.version, "commit": COMMIT}


@app.get("/qr.svg")
def qr(request: Request):
    svg = segno.make(str(request.base_url)).svg_inline(scale=10, border=2, light="white")
    return Response(svg.replace("<svg", '<svg xmlns="http://www.w3.org/2000/svg"', 1), media_type="image/svg+xml")


@app.get("/")
def draw_page():
    return FileResponse(ROOT / "static" / "index.html")


@app.get("/live")
def live_page():
    return FileResponse(ROOT / "static" / "live.html")
