"""Archive old telemetry data to prevent unbounded growth."""

import re
import shutil
import time
from pathlib import Path

# The relay names files telemetry_<epoch-ms>_<nonce>.json.
_RELAY_FILENAME = re.compile(r"^telemetry_(\d{12,14})_")


def _file_age_reference(filepath: Path) -> float:
    """When the telemetry was received, in epoch seconds.

    A fresh git checkout gives every file the checkout time as its mtime, so in
    CI the mtime never looks old. Use the timestamp the relay put in the file
    name when there is one, and fall back to mtime otherwise.
    """
    match = _RELAY_FILENAME.match(filepath.name)
    if match:
        return int(match.group(1)) / 1000.0
    return filepath.stat().st_mtime


def archive_old_telemetry(days: int = 90, base_dir: Path | None = None):
    if base_dir is None:
        base_dir = Path(__file__).resolve().parent.parent
    drop_dir = base_dir / "telemetry_drop"
    archive_dir = base_dir / "archived_logs"
    
    if not drop_dir.exists():
        print(f"Directory {drop_dir} does not exist. Nothing to archive.")
        return

    archive_dir.mkdir(parents=True, exist_ok=True)

    cutoff_time = time.time() - (days * 24 * 60 * 60)
    
    count = 0
    for filepath in drop_dir.glob("*.json"):
        if _file_age_reference(filepath) < cutoff_time:
            shutil.move(str(filepath), str(archive_dir / filepath.name))
            count += 1
            
    print(f"Archived {count} telemetry files older than {days} days.")

if __name__ == "__main__":
    archive_old_telemetry()
