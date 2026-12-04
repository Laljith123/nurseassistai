import json
import pickle
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from scripts.ingest_telemetry import ingest_telemetry_directory, telemetry_event_to_example

FIXTURE = Path(__file__).parent / "fixtures" / "sample_telemetry.json"


def test_documented_shape_is_ingested(tmp_path):
    drop = tmp_path / "drop"
    drop.mkdir()
    (drop / "a.json").write_text(FIXTURE.read_text())
    out = tmp_path / "out.pkl"
    assert ingest_telemetry_directory(drop, out) == 3
    examples = pickle.loads(out.read_bytes())
    assert examples[0].transcript.startswith("Patient reports mild headache")


def test_app_upload_shape_is_ingested():
    # This is exactly what TelemetryService uploads: raw telemetry_queue rows.
    row = {
        "id": 7,
        "redacted_transcript": "[NAME] reports nausea after lunch",
        "suggested_labels": json.dumps(["Nausea", "Fever"]),
        "accepted_labels": json.dumps(["Nausea"]),
        "created_at": 1764800000000,
        "synced_at": None,
    }
    example = telemetry_event_to_example(row)
    assert example is not None
    assert example.transcript == "[NAME] reports nausea after lunch"
    assert [o["name"] for o in example.observations] == ["Nausea"]


def test_identifiers_are_stable():
    row = {"transcript": "BP 120/80", "accepted_labels": ["Blood pressure"]}
    assert telemetry_event_to_example(row).identifier == telemetry_event_to_example(row).identifier


def test_bad_rows_are_skipped():
    assert telemetry_event_to_example({"accepted_labels": ["x"]}) is None
    assert telemetry_event_to_example("not a dict") is None
    assert telemetry_event_to_example({"transcript": "ok", "accepted_labels": "not json"}).observations == ()
