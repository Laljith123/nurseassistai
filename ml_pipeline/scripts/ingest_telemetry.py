"""Ingest implicit usage telemetry to adapt the observation model.

This script simulates receiving anonymized, privacy-scrubbed telemetry logs
from the field. It reads JSON logs from the `telemetry_drop/` directory,
where each log represents an interaction: a transcript and the set of
AI-proposed chart labels that the nurse *actually accepted* (implicit positive
feedback).

These telemetry logs are converted into SYNUR-compatible examples and saved
to a local cache, allowing the weekly GitHub Action to combine them with the
base synthetic dataset for continual reinforcement learning.
"""

from __future__ import annotations

import hashlib
import json
import pickle
import sys
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parent.parent))
from config import settings
from scripts.synur_dataset import SynurExample


def _parse_labels(raw) -> list[str]:
    """Labels arrive as a list, or as a JSON-encoded list string (the app
    stores them that way in its SQLite telemetry_queue)."""
    if isinstance(raw, str):
        try:
            raw = json.loads(raw)
        except json.JSONDecodeError:
            return []
    if not isinstance(raw, list):
        return []
    return [label for label in raw if isinstance(label, str) and label.strip()]


def telemetry_event_to_example(log) -> SynurExample | None:
    """Convert one telemetry event into a training example.

    Accepts both the documented shape ``{"transcript", "accepted_labels"}`` and
    the shape the app actually uploads, which is a raw ``telemetry_queue`` row:
    ``{"redacted_transcript", "accepted_labels": "<json list>", ...}``. Before
    this, every real event from the app was silently skipped.
    """
    if not isinstance(log, dict):
        return None
    transcript = log.get("transcript") or log.get("redacted_transcript")
    if not transcript or not isinstance(transcript, str):
        return None
    accepted_labels = _parse_labels(log.get("accepted_labels", []))
    observations = tuple({"name": label, "value": "Present"} for label in accepted_labels)
    # A content hash keeps identifiers stable between runs, so retraining on the
    # same data gives the same split and the same model.
    digest = hashlib.sha256(
        (transcript + "|" + ",".join(sorted(accepted_labels))).encode("utf-8")
    ).hexdigest()[:12]
    return SynurExample(
        identifier=f"telemetry-{digest}",
        transcript=transcript,
        observations=observations,
    )


def ingest_telemetry_directory(drop_dir: Path, output_path: Path) -> int:
    """Read all JSON telemetry files, convert to SynurExamples, and save."""
    if not drop_dir.exists():
        print(f"Telemetry directory {drop_dir} does not exist.")
        return 0

    examples: list[SynurExample] = []
    
    for file_path in sorted(drop_dir.glob("*.json")):
        try:
            data = json.loads(file_path.read_text(encoding="utf-8"))
            # Expecting a format like:
            # {
            #   "transcript": "patient reports fever",
            #   "accepted_labels": ["Fever", "Chills"]
            # }
            if isinstance(data, list):
                logs = data
            elif isinstance(data, dict):
                logs = [data]
            else:
                continue

            for log in logs:
                example = telemetry_event_to_example(log)
                if example is not None:
                    examples.append(example)
        except Exception as error:
            print(f"Error parsing telemetry file {file_path.name}: {error}")

    if examples:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        with output_path.open("wb") as file:
            pickle.dump(examples, file)
        print(f"Ingested {len(examples)} telemetry examples to {output_path}")
    else:
        print("No valid telemetry examples found.")

    return len(examples)


if __name__ == "__main__":
    drop_dir = settings.BASE_DIR / "telemetry_drop"
    output_path = settings.DATA_DIR / ".cache" / "telemetry" / "telemetry_examples.pkl"
    ingested_count = ingest_telemetry_directory(drop_dir, output_path)
    if ingested_count == 0:
        sys.exit(0)  # Normal exit, workflow handles conditional training
