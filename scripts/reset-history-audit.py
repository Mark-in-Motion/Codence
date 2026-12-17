#!/usr/bin/env python3
"""Back up the JSON store and preview reset-history cleanup without changing live data."""

import argparse
from collections import Counter
from copy import deepcopy
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import tempfile

REFERENCE_DATE = datetime(2001, 1, 1, tzinfo=timezone.utc)
TOLERANCE = 60
MAX_GAPS = {300: 3_600, 10_080: 86_400}
CATEGORIES = ("kept", "removed_from_reset_history", "reclassified", "unresolved")


def manifest(root):
    files = {}
    for path in sorted(root.rglob("*")):
        if path.is_symlink() or (path.is_file() and path.suffix != ".json"):
            raise ValueError(f"Unexpected storage entry: {path}")
        if path.is_file():
            data = path.read_bytes()
            json.loads(data)
            files[str(path.relative_to(root))] = hashlib.sha256(data).hexdigest()
    if not {"History/reset_history.json", "History/usage_history.json"} <= files.keys():
        raise ValueError("Expected reset and usage history files are missing")
    return files


def backup(source, destination):
    if source.resolve() in (destination.resolve(), *destination.resolve().parents):
        raise ValueError("The backup must be outside the live storage directory")
    before = manifest(source)
    destination.mkdir(mode=0o700, parents=True)
    copy_root = destination / "Codence"
    for relative in before:
        target = copy_root / relative
        target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with target.open("xb") as output:
            output.write((source / relative).read_bytes())
    if manifest(copy_root) != before or manifest(source) != before:
        raise ValueError("Source changed during backup or hashes differ. Retry in a new directory.")
    (destination / "sha256.json").write_text(json.dumps(before, indent=2) + "\n")
    return before


def idle(reading, observed, quota):
    return reading["remaining"] == 100 and abs(
        reading["expectedAt"] - observed - quota * 60
    ) <= TOLERANCE


def disposition(event):
    previous, current = event["previous"], event["current"]
    quota = event["quota"]
    start, end = event["possibleFrom"], event["possibleThrough"]
    expected = event.get("expectedResetAt", previous["expectedAt"])
    implied_start = current["expectedAt"] - quota * 60
    if event.get("classificationOverride") is not None or event.get("note") is not None:
        return "kept", "user classification or note", None
    if quota not in MAX_GAPS or not start <= event["previousObservationAt"] <= end:
        return "unresolved", "insufficient timing evidence", None
    before_idle = idle(previous, event["previousObservationAt"], quota)
    after_idle = idle(current, event["detectedAt"], quota)
    if event["evidence"] == "countdownOnly":
        if before_idle and after_idle:
            return "removed_from_reset_history", "idle sliding timestamp", None
        if before_idle and current["remaining"] < 100 and start <= implied_start <= end:
            return "removed_from_reset_history", "first use after idle", None
        return "unresolved", "timestamp change without verified replenishment", None
    if event["evidence"] != "replenished" or current["remaining"] <= previous["remaining"]:
        return "unresolved", "insufficient allowance evidence", None
    classification = event["automaticClassification"]
    if classification in ("early", "scheduled"):
        return "kept", "classified with observed replenishment", None
    if classification == "unknown" and end - start <= MAX_GAPS[quota]:
        if expected - end > TOLERANCE:
            return "reclassified", "replenishment range ends before schedule", "early"
        schedule_evidence = event["detectedAt"] if after_idle else implied_start
        if start <= expected <= end and abs(schedule_evidence - expected) <= TOLERANCE:
            return "reclassified", "replenishment range overlaps schedule", "scheduled"
    return "unresolved", "replenishment timing remains ambiguous", None


def timestamp(seconds):
    return (REFERENCE_DATE + timedelta(seconds=seconds)).isoformat(timespec="seconds")


def preview(directory):
    hashes = json.loads((directory / "sha256.json").read_text())
    root = directory / "Codence"
    if manifest(root) != hashes:
        raise ValueError("Backup verification failed")
    archive = json.loads((root / "History/reset_history.json").read_text())
    results = {key: Counter() for key in CATEGORIES}
    quota_counts = {key: Counter() for key in CATEGORIES}
    examples = {}
    for events in archive["eventsByAccount"].values():
        for event in sorted(events, key=lambda event: (event["detectedAt"], event["id"])):
            category, reason, proposed = disposition(event)
            quota = str(event["quota"])
            results[category][reason] += 1
            quota_counts[category][quota] += 1
            examples.setdefault((category, reason, quota), {
                "id": event["id"],
                "quota_minutes": event["quota"],
                "detected_at_utc": timestamp(event["detectedAt"]),
                "possible_from_utc": timestamp(event["possibleFrom"]),
                "possible_through_utc": timestamp(event["possibleThrough"]),
                "previous_expected_utc": timestamp(event.get("expectedResetAt", event["previous"]["expectedAt"])),
                "reported_expected_utc": timestamp(event["current"]["expectedAt"]),
                "remaining_before": event["previous"]["remaining"],
                "remaining_after": event["current"]["remaining"],
                "automatic_classification": event["automaticClassification"],
                "proposed_classification": proposed,
            })
    return {
        "reset_archive_sha256": hashes["History/reset_history.json"],
        "total": sum(counts.total() for counts in results.values()),
        "counts": {key: counts.total() for key, counts in results.items()},
        "by_reason": results,
        "by_quota_minutes": quota_counts,
        "examples": [
            {"category": category, "reason": reason, **example}
            for (category, reason, _), example in sorted(examples.items())
        ],
    }


def apply(directory, source):
    report = preview(directory)
    relative = Path("History/reset_history.json")
    path = source / relative
    original = (directory / "Codence" / relative).read_bytes()
    archive = deepcopy(json.loads(original))
    for events in archive["eventsByAccount"].values():
        for event in events:
            category, reason, proposed = disposition(event)
            if category == "removed_from_reset_history":
                event["discardReason"] = reason
            elif category == "reclassified":
                event["reviewedClassification"] = proposed
    updated = json.dumps(archive, separators=(",", ":"), allow_nan=False).encode()
    live = path.read_bytes()
    if live == updated:
        return {"status": "already applied", "counts": report["counts"]}
    if live != original:
        raise ValueError("Live reset history changed since backup. Back up and preview again with Codence quit.")
    if archive == json.loads(original):
        return {"status": "no changes", "counts": report["counts"]}
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".reset-history-", delete=False) as output:
        pending = Path(output.name)
        try:
            output.write(updated)
            output.flush()
            os.fsync(output.fileno())
            if path.read_bytes() != original:
                raise ValueError("Live reset history changed before commit")
            os.replace(pending, path)
        finally:
            pending.unlink(missing_ok=True)
    if path.read_bytes() != updated:
        raise ValueError("Migration verification failed. The original is available in the verified backup.")
    return {"status": "applied", "counts": report["counts"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    backup_parser = commands.add_parser("backup")
    backup_parser.add_argument("destination", type=Path)
    backup_parser.add_argument("--source", type=Path, default=Path.home() / "Library/Application Support/Codence")
    preview_parser = commands.add_parser("preview")
    preview_parser.add_argument("directory", type=Path)
    apply_parser = commands.add_parser("apply", help="Apply a reviewed preview with Codence quit")
    apply_parser.add_argument("directory", type=Path)
    apply_parser.add_argument("--source", type=Path, default=Path.home() / "Library/Application Support/Codence")
    args = parser.parse_args()
    if args.command == "backup":
        result = backup(args.source, args.destination)
    elif args.command == "preview":
        result = preview(args.directory)
    else:
        result = apply(args.directory, args.source)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
