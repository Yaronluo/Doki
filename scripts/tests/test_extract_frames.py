import shutil
import subprocess
import sys
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]
REPO = SCRIPTS.parent
SWIFT = shutil.which("swift")
SWIFTC = shutil.which("swiftc")


@unittest.skipUnless(SWIFT and SWIFTC, "Swift toolchain required")
class ExtractFramesTests(unittest.TestCase):
    def test_script_parses(self):
        result = subprocess.run(
            [SWIFTC, "-parse", str(SCRIPTS / "extract-frames.swift")],
            cwd=REPO, text=True, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(
        sys.platform == "darwin",
        "extract-frames.swift imports macOS AVFoundation/AppKit frameworks",
    )
    def test_usage_without_arguments(self):
        result = subprocess.run(
            [SWIFT, str(SCRIPTS / "extract-frames.swift")],
            cwd=REPO, text=True, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 2)
        self.assertIn("usage", result.stderr)


if __name__ == "__main__":
    unittest.main()
