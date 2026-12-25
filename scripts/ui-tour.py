#!/usr/bin/env python3
"""Capture frames without turning an interrupted test into a successful tour."""
import argparse
import math
import os
from pathlib import Path
import subprocess
import signal
import sys
import time

from acceptance import ROOT, fingerprint, interrupt, now, record_xctest, save, stop_group, task_dir


def main():
    signal.signal(signal.SIGTERM, interrupt)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("test")
    parser.add_argument("output", type=Path)
    parser.add_argument("delay", nargs="?", type=float, default=12)
    parser.add_argument("frames", nargs="?", type=int, default=35)
    parser.add_argument("interval", nargs="?", type=float, default=2)
    args = parser.parse_args()
    if os.environ.get("DOKI_TV_LANE_HELD") != "1" or not os.environ.get("DOKI_TV_LANE_PID"):
        parser.error("run inside scripts/tv-lane.sh --task ID exec -- bash scripts/run-ui-tour.sh ...")
    if (not math.isfinite(args.delay) or not math.isfinite(args.interval) or args.delay < 0 or
            args.interval <= 0 or not 1 <= args.frames <= 300):
        parser.error("delay >= 0, interval > 0, frames 1..300 required")
    budget = args.delay + args.frames * args.interval + 60
    if budget > 600:
        parser.error("tour including completion grace must fit a 600-second hard timeout")
    directory = task_dir(os.environ["DOKI_TASK"])
    out = args.output.resolve()
    if not out.is_relative_to(directory.resolve()) or out == directory.resolve():
        parser.error("output must be a new subdirectory of this task's .local/artifacts directory")
    out.mkdir(parents=True, exist_ok=False)
    before = fingerprint()
    device = os.environ["DOKI_TV_DEVICE"]
    common = ["xcodebuild", "-project", str(ROOT / "Doki.xcodeproj"), "-scheme", "DokiTV",
              "-destination", "platform=tvOS Simulator,id=" + device,
              "-derivedDataPath", str(ROOT / ".local/DerivedData"),
              "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-"]
    summary = {"status": "in_progress", "test": args.test, "fingerprint": before,
               "device": device, "captured": [], "errors": []}
    record_path = directory / "runs" / ("tour-" + out.name + ".json")
    record = {"kind": "tour", "fingerprint": before, "time": now(),
              "status": "in_progress", "command": [args.test], "log": str(out / "tour.json")}
    save(record_path, record)
    process = None
    deadline = time.monotonic() + budget
    phase = "build"
    result = 1
    try:
        with (out / "test.log").open("w") as log:
            for phase, command in [
                ("build", common + ["build-for-testing"]),
                ("install", ["xcrun", "simctl", "install", device,
                             str(ROOT / ".local/DerivedData/Build/Products/Debug-appletvsimulator/Doki.app")]),
            ]:
                process = subprocess.Popen(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                                           start_new_session=True)
                code = process.wait(timeout=max(0.01, deadline - time.monotonic()))
                if code:
                    raise RuntimeError(f"{phase} exited {code}")
            phase = "test"
            bundle = out / "tour.xcresult"
            process = subprocess.Popen(common + ["test-without-building", "-parallel-testing-enabled", "NO",
                                                  "-only-testing:" + args.test, "-resultBundlePath", str(bundle)],
                                       cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
            next_frame = time.monotonic() + args.delay
            while process.poll() is None:
                current = time.monotonic()
                if current >= deadline:
                    raise subprocess.TimeoutExpired(process.args, budget)
                if current >= next_frame and len(summary["captured"]) < args.frames:
                    image = out / f"frame-{len(summary['captured']) + 1:03}.png"
                    shot = subprocess.run(["xcrun", "simctl", "io", device, "screenshot", str(image)],
                                          stdout=log, stderr=subprocess.STDOUT,
                                          timeout=min(15, max(0.01, deadline - current)))
                    if shot.returncode or not image.is_file() or not image.stat().st_size:
                        raise RuntimeError("screenshot failed or produced no data")
                    summary["captured"].append(image.name)
                    next_frame = time.monotonic() + args.interval
                time.sleep(0.1)
            code = process.wait()
            if not summary["captured"]:
                summary["errors"].append("test completed before any screenshot was captured")
            result = record_xctest(argparse.Namespace(task=directory.name, bundle=str(bundle),
                                                     fingerprint=before, exit_code=code, expected=[args.test]))
            if result:
                summary["errors"].append("XCTest completion/required-case gate failed")
    except (subprocess.TimeoutExpired, KeyboardInterrupt, RuntimeError, OSError) as error:
        summary["errors"].append(f"{phase}: {type(error).__name__}: {error}")
    finally:
        if process is not None:
            stop_group(process)
        summary["status"] = "passed" if not summary["errors"] and not result else "failed"
        save(out / "tour.json", summary)
        record["status"] = summary["status"]
        save(record_path, record)
    print(f"tour {summary['status']}: {len(summary['captured'])} screenshots; {out / 'tour.json'}")
    return int(summary["status"] != "passed")


if __name__ == "__main__":
    sys.exit(main())
