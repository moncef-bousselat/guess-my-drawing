from fastapi.testclient import TestClient
from samples import DOODLES, SAMPLES

from app import MODEL, app

client = TestClient(app)


def first_guess(strokes):
    return client.post("/predict", json={"strokes": strokes}).json()["guesses"][0]


def test_health():
    health = client.get("/health").json()
    assert health["status"] == "ok" and health["commit"]


def test_bad_drawing_is_rejected():
    assert client.post("/predict", json={"strokes": []}).status_code == 422
    assert client.post("/predict", json={"strokes": [[[5, 5]]]}).status_code == 422


def test_a_single_dot_does_not_crash():
    assert 0 <= first_guess([[[0.5, 0.5]]])["confidence"] <= 1


def test_model_is_good_at_what_it_claims_to_know():
    """The quality gate: a version that fails on its own labels never ships."""
    known = {name: s for name, s in SAMPLES.items() if name in MODEL.labels}
    right = sum(first_guess(strokes)["label"] == name for name, strokes in known.items())
    assert known and right / len(known) >= 0.7, f"only {right}/{len(known)} recognised"


def test_model_always_answers_with_something_it_knows():
    assert first_guess(DOODLES["cat"])["label"] in MODEL.labels
