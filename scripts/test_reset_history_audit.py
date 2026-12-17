import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "reset_history_audit", Path(__file__).with_name("reset-history-audit.py")
)
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


class ResetHistoryAuditTests(unittest.TestCase):
    def test_preview_preserves_manual_edits_and_is_repeatable(self):
        idle_slide = {
            "quota": 10_080, "evidence": "countdownOnly", "automaticClassification": "unknown",
            "previous": {"remaining": 100, "expectedAt": 604_800},
            "current": {"remaining": 100, "expectedAt": 605_100},
            "previousObservationAt": 0, "possibleFrom": 0, "possibleThrough": 300,
            "detectedAt": 300,
        }
        untouched = dict(idle_slide, id="idle")
        manually_confirmed = dict(idle_slide, id="manual", classificationOverride="manual")
        annotated = dict(idle_slide, id="note", note="Keep these observations")
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "live"
            history = source / "History"
            history.mkdir(parents=True)
            archive = history / "reset_history.json"
            raw_history = history / "usage_history.json"
            archive.write_text(json.dumps({
                "eventsByAccount": {"first": [untouched, manually_confirmed, annotated]}
            }))
            raw_history.write_text('[{"sample": "preserved"}]')
            destination = root / "backup"
            before = audit.backup(source, destination)
            report = audit.preview(destination)
            self.assertEqual(report["counts"], {
                "kept": 2, "removed_from_reset_history": 1, "reclassified": 0, "unresolved": 0
            })
            self.assertEqual(audit.preview(destination), report)
            self.assertEqual(audit.manifest(source), before)
            copied_archive = destination / "Codence/History/reset_history.json"
            self.assertEqual(json.loads(copied_archive.read_text())["eventsByAccount"]["first"],
                             [untouched, manually_confirmed, annotated])
            self.assertEqual(audit.apply(destination, source)["status"], "applied")
            migrated = json.loads(archive.read_text())["eventsByAccount"]["first"]
            self.assertEqual(migrated, [dict(untouched, discardReason="idle sliding timestamp"),
                                        manually_confirmed, annotated])
            self.assertEqual(audit.apply(destination, source)["status"], "already applied")
            self.assertEqual(raw_history.read_text(), '[{"sample": "preserved"}]')
            archive.write_text("{}")
            with self.assertRaisesRegex(ValueError, "changed since backup"):
                audit.apply(destination, source)
            copied_archive.write_text("{}")
            with self.assertRaisesRegex(ValueError, "Backup verification failed"):
                audit.preview(destination)


if __name__ == "__main__":
    unittest.main()
