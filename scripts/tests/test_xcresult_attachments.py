import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("xcresult_attachments", SCRIPTS / "xcresult_attachments.py")
attachments = importlib.util.module_from_spec(spec)
spec.loader.exec_module(attachments)


class XcresultAttachmentTests(unittest.TestCase):
    def test_readable_name_strips_export_uuid(self):
        self.assertEqual(
            attachments.readable_name(
                "ios-continue-stills-home_0_7DA77DB6-4E91-4F32-8289-572AF46AEDC7.png"),
            "ios-continue-stills-home.png")
        self.assertEqual(attachments.readable_name("plain.png"), "plain.png")

    def test_rename_is_idempotent_and_skips_existing_targets(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            (directory / "A.png").write_bytes(b"a")
            (directory / "B.png").write_bytes(b"b")
            (directory / "manifest.json").write_text(json.dumps([{"attachments": [
                {"exportedFileName": "A.png", "suggestedHumanReadableName": "home_0_AAAA.png"},
                {"exportedFileName": "B.png", "suggestedHumanReadableName": "home_0_AAAA.png"},
            ]}]))
            self.assertEqual(attachments.rename_exported(directory), [("A.png", "home.png")])
            self.assertTrue((directory / "home.png").exists())
            self.assertTrue((directory / "B.png").exists())
            self.assertEqual(attachments.rename_exported(directory), [])

    def test_missing_manifest_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaisesRegex(ValueError, "manifest"):
                attachments.rename_exported(Path(tmp))


if __name__ == "__main__":
    unittest.main()
