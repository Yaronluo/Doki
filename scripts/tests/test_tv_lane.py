import json
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

REPO = pathlib.Path(__file__).resolve().parents[2]
SCRIPT = REPO / "scripts" / "tv-lane.sh"


def run(cmd, cwd, env=None):
    return subprocess.run(cmd, cwd=cwd, env=env, text=True, capture_output=True, timeout=30)


@unittest.skipUnless(sys.platform == "darwin" and SCRIPT.exists(), "tv-lane.sh requires macOS")
class LaneLockTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)
        self.lock = self.dir / "lane.lock"
        self.env = os.environ.copy()
        self.env["DOKI_TV_LANE_LOCK"] = str(self.lock)
        self.env["DOKI_TV_LANE_LOG"] = str(self.dir / "lane.log")
        for key in ("DOKI_TV_LANE_HELD", "DOKI_TV_LANE_PID", "DOKI_TV_LANE_MARKER", "DOKI_TASK"):
            self.env.pop(key, None)
        self.procs = []

    def tearDown(self):
        for process in self.procs:
            self.stop(process)
        self.tmp.cleanup()

    def stop(self, process):
        if process.poll() is None:
            try:
                os.killpg(process.pid, signal.SIGTERM)
                process.wait(timeout=5)
            except (ProcessLookupError, subprocess.TimeoutExpired):
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait(timeout=5)
        for stream in (process.stdout, process.stderr):
            if stream is not None and not stream.closed:
                stream.close()

    def lane(self, *args, timeout=20):
        return run([str(SCRIPT), *args], self.dir, self.env)

    def start_lane(self, *args):
        process = subprocess.Popen(
            [str(SCRIPT), *args], cwd=self.dir, env=self.env, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        self.procs.append(process)
        return process

    def wait_for(self, predicate, timeout=5.0):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if predicate():
                return True
            time.sleep(0.05)
        return False

    def busy(self):
        result = self.lane("status")
        return "lane: busy" in result.stdout

    def test_exec_runs_inside_lane_and_releases(self):
        result = self.lane("--task", "SELFTEST", "exec", "--",
                           "sh", "-c", "echo inside; echo task=$DOKI_TASK")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("inside", result.stdout)
        self.assertIn("task=SELFTEST", result.stdout)
        self.assertFalse((self.lock.with_name(self.lock.name + ".meta")).exists())
        self.assertEqual(self.lane("status").stdout.splitlines()[0], "lane: free")

    def test_busy_lane_refuses_second_command(self):
        holder = self.start_lane("--task", "HOLD", "exec", "--", "sleep", "10")
        self.assertTrue(self.wait_for(self.busy), "holder never acquired the lane")

        result = self.lane("--task", "SECOND", "exec", "--", "echo", "should-not-run")
        self.assertEqual(result.returncode, 75, result.stderr)
        self.assertNotIn("should-not-run", result.stdout)
        self.assertIn("lane is busy", result.stderr)
        self.assertIn("HOLD", result.stderr)
        self.assertIsNone(holder.poll())

    def test_wait_queues_until_owner_releases(self):
        holder = self.start_lane("exec", "--", "sleep", "2")
        self.assertTrue(self.wait_for(self.busy), "holder never acquired the lane")

        started = time.monotonic()
        result = self.lane("--wait", "exec", "--", "echo", "queued")
        elapsed = time.monotonic() - started
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("queued", result.stdout)
        self.assertGreater(elapsed, 0.5)
        holder.wait(timeout=10)
        self.assertEqual(self.lane("status").stdout.splitlines()[0], "lane: free")

    def test_command_status_is_propagated(self):
        result = self.lane("exec", "--", "sh", "-c", "exit 7")
        self.assertEqual(result.returncode, 7)

    def test_wait_timeout_gives_up_without_running(self):
        holder = self.start_lane("--task", "HOLD", "exec", "--", "sleep", "5")
        self.assertTrue(self.wait_for(self.busy), "holder never acquired the lane")

        started = time.monotonic()
        result = self.lane("--wait", "--wait-timeout", "1", "exec", "--", "echo", "should-not-run")
        elapsed = time.monotonic() - started
        self.assertEqual(result.returncode, 75, result.stderr)
        self.assertIn("timed out", result.stderr)
        self.assertNotIn("should-not-run", result.stdout)
        self.assertLess(elapsed, 4)

    def test_lane_log_records_start_and_end(self):
        result = self.lane("--task", "LOG-TEST", "exec", "--", "sh", "-c", "exit 3")
        self.assertEqual(result.returncode, 3)

        result = self.lane("log", "-n", "10")
        self.assertEqual(result.returncode, 0, result.stderr)
        entries = [json.loads(line) for line in result.stdout.splitlines() if line.startswith("{")]
        starts = [e for e in entries if e["event"] == "start"]
        ends = [e for e in entries if e["event"] == "end"]
        self.assertTrue(any(e["task"] == "LOG-TEST" and e["command"] == "exec" for e in starts))
        self.assertTrue(any(e["task"] == "LOG-TEST" and e["exit"] == 3 for e in ends))

    def test_old_metadata_does_not_make_a_free_lane_look_busy(self):
        meta = self.lock.with_name(self.lock.name + ".meta")
        meta.write_text("pid=999999\ntoken=dead\ntask=OLD\n")
        result = self.lane("status")
        self.assertIn("lane: free", result.stdout)
        self.assertEqual(self.lane("exec", "--", "true").returncode, 0)


@unittest.skipUnless(sys.platform == "darwin" and SCRIPT.exists() and shutil.which("git"),
                     "tv-lane.sh archive requires macOS and git")
class ArchiveTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)
        self.root = self.dir / "main"
        self.root.mkdir()
        self.git("init", "-q")
        self.git("config", "user.email", "lane@example.invalid")
        self.git("config", "user.name", "Lane Test")
        (self.root / "README").write_text("fixture\n")
        self.git("add", "README")
        self.git("commit", "-q", "-m", "fixture")
        self.worktree = self.dir / "worktree"
        subprocess.run(["git", "worktree", "add", "--detach", str(self.worktree), "HEAD"],
                       cwd=self.root, check=True, capture_output=True, text=True)
        self.task = "ARCHIVE-SELFTEST"
        self.source = self.worktree / ".local" / "artifacts" / self.task
        self.source.mkdir(parents=True)
        (self.source / "proof.txt").write_text("evidence\n")
        self.env = os.environ.copy()
        self.env["DOKI_TV_LANE_LOCK"] = str(self.dir / "lane.lock")

    def tearDown(self):
        subprocess.run(["git", "worktree", "remove", "--force", str(self.worktree)],
                       cwd=self.root, capture_output=True)
        self.tmp.cleanup()

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.root, check=True,
                              capture_output=True, text=True)

    def archive(self):
        return run([str(SCRIPT), "archive", self.task], self.worktree, self.env)

    def test_archive_moves_evidence_to_main_worktree(self):
        result = self.archive()
        self.assertEqual(result.returncode, 0, result.stderr)
        target = self.root / ".local" / "artifacts" / self.task
        self.assertEqual((target / "proof.txt").read_text(), "evidence\n")
        self.assertFalse(self.source.exists())

    def test_archive_refuses_to_overwrite_existing_evidence(self):
        target = self.root / ".local" / "artifacts" / self.task
        target.mkdir(parents=True)
        (target / "keep.txt").write_text("keep\n")
        result = self.archive()
        self.assertEqual(result.returncode, 2)
        self.assertIn("already exists", result.stderr)
        self.assertTrue((target / "keep.txt").exists())
        self.assertTrue((self.source / "proof.txt").exists())


@unittest.skipUnless(sys.platform == "darwin" and SCRIPT.exists() and shutil.which("git"),
                     "verify tests require macOS and git")
class VerifyTests(unittest.TestCase):
    DEVICE = "A3FD875C-F0DC-4BCE-880D-C4F6680D3C97"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)
        self.repo = self.dir / "repo"
        self.repo.mkdir()
        (self.repo / "scripts" / "lib").mkdir(parents=True)
        self.script = self.repo / "scripts" / "tv-lane.sh"
        shutil.copy2(SCRIPT, self.script)
        shutil.copy2(SCRIPT.parent / "lib" / "lane-common.sh",
                     self.repo / "scripts" / "lib" / "lane-common.sh")
        shutil.copy2(SCRIPT.with_name("acceptance.py"), self.repo / "scripts" / "acceptance.py")
        shutil.copy2(SCRIPT.with_name("tv-opt-in-tests.txt"),
                     self.repo / "scripts" / "tv-opt-in-tests.txt")
        (self.repo / ".gitignore").write_text(".local/\n")
        self.git("init", "-q")
        self.git("config", "user.email", "lane@example.invalid")
        self.git("config", "user.name", "Lane Test")
        (self.repo / "README").write_text("fixture\n")
        self.git("add", "README")
        self.git("commit", "-q", "-m", "fixture")
        (self.repo / ".local" / "DerivedData" / "Build" / "Products" /
         "Debug-appletvsimulator" / "Doki.app").mkdir(parents=True)

        self.bin = self.dir / "bin"
        self.bin.mkdir()
        self.calls = self.dir / "calls"
        self.calls.write_text("")
        self.write_fake("xcodebuild", """#!/bin/sh
printf 'xcodebuild' >> "$CALL_LOG"
for a in "$@"; do printf ' %s' "$a" >> "$CALL_LOG"; done
printf '\n' >> "$CALL_LOG"
case " $* " in
  *" build-for-testing "*) [ "${FAIL_BUILD:-0}" = "1" ] && exit 1 ;;
esac
next=0
for a in "$@"; do
  if [ "$next" = 1 ]; then mkdir -p "$a"; next=0; fi
  [ "$a" = "-resultBundlePath" ] && next=1
done
exit 0
""")
        self.write_fake("xcrun", """#!/bin/sh
printf 'xcrun' >> "$CALL_LOG"
for a in "$@"; do printf ' %s' "$a" >> "$CALL_LOG"; done
printf '\n' >> "$CALL_LOG"
case "$1 $2" in
  "simctl list") echo "    Apple TV 4K (3rd generation) (at 1080p) (A3FD875C-F0DC-4BCE-880D-C4F6680D3C97) (Booted)" ;;
  "xcresulttool get")
    case "$4" in
      summary) echo '{"result":"Passed","totalTestCount":1}' ;;
      tests) echo '{"testNodes":[{"nodeType":"Test Case","nodeIdentifierURL":"test://com.apple.xcode/Doki/Demo/testX/testOne","result":"Passed"}]}' ;;
    esac ;;
esac
exit 0
""")
        self.env = os.environ.copy()
        self.env["PATH"] = f"{self.bin}:{self.env.get('PATH', '')}"
        self.env["CALL_LOG"] = str(self.calls)
        self.env["DOKI_TV_LANE_LOCK"] = str(self.dir / "lane.lock")
        self.env["DOKI_TV_LANE_LOG"] = str(self.dir / "lane.log")
        for key in ("DOKI_TV_LANE_HELD", "DOKI_TV_LANE_PID", "DOKI_TV_LANE_MARKER", "DOKI_TASK"):
            self.env.pop(key, None)

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.repo, check=True,
                              capture_output=True, text=True)

    def write_fake(self, name, body):
        path = self.bin / name
        path.write_text(body)
        path.chmod(0o755)

    def verify(self, *args, extra_env=None):
        env = self.env.copy()
        env.update(extra_env or {})
        return run([str(self.script), "--task", "VERIFY", "--device", self.DEVICE, "verify", *args],
                   self.repo, env)

    def calls_list(self):
        return [line for line in self.calls.read_text().splitlines() if line]

    def test_verify_builds_installs_tests_and_logs_one_run(self):
        result = self.verify("--", "-only-testing:Demo/testX")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls_list()
        build = next(i for i, line in enumerate(calls) if "build-for-testing" in line)
        terminate = next(i for i, line in enumerate(calls) if "simctl terminate" in line)
        install = next(i for i, line in enumerate(calls) if "simctl install" in line)
        test = next(i for i, line in enumerate(calls) if "test-without-building" in line)
        self.assertLess(build, terminate)
        self.assertLess(terminate, install)
        self.assertLess(install, test)
        self.assertIn("-only-testing:Demo/testX", calls[test])
        self.assertNotIn("-only-testing", calls[build])

        entries = [json.loads(line) for line in (self.dir / "lane.log").read_text().splitlines()]
        starts = [e for e in entries if e["event"] == "start"]
        ends = [e for e in entries if e["event"] == "end"]
        self.assertTrue(any(e["command"] == "verify" and e["task"] == "VERIFY" for e in starts))
        self.assertTrue(any(e["command"] == "verify" and e["exit"] == 0 for e in ends))

    def test_verify_stops_when_build_fails(self):
        result = self.verify("--", "-only-testing:Demo/testX", extra_env={"FAIL_BUILD": "1"})
        self.assertEqual(result.returncode, 1, result.stderr)
        calls = self.calls_list()
        self.assertTrue(any("build-for-testing" in line for line in calls))
        self.assertFalse(any("simctl install" in line for line in calls))
        self.assertFalse(any("test-without-building" in line for line in calls))

    def test_verify_skip_build_installs_and_tests(self):
        # Current contract: skip-build can only reuse this implementation's
        # successful verify build; a naked pre-existing app is insufficient.
        built = self.verify("--", "-only-testing:Demo/testX")
        self.assertEqual(built.returncode, 0, built.stderr)
        self.calls.write_text("")
        result = self.verify("--skip-build", "--", "-only-testing:Demo/testX")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls_list()
        self.assertFalse(any("build-for-testing" in line for line in calls))
        self.assertTrue(any("simctl install" in line for line in calls))
        self.assertTrue(any("test-without-building" in line for line in calls))

    def test_verify_requires_task(self):
        result = run([str(SCRIPT), "--device", self.DEVICE, "verify", "--", "-only-testing:Demo/testX"],
                     self.repo, self.env)
        self.assertEqual(result.returncode, 2)
        self.assertIn("needs --task", result.stderr)

    def test_verify_skip_opt_in_excludes_known_live_tests(self):
        result = self.verify("--skip-opt-in", "--", "-only-testing:Demo/testX")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls_list()
        test = next(line for line in calls if "test-without-building" in line)
        self.assertIn("-skip-testing:DokiTVTests/AppModelTests/testLiveSubjectRecommendations", test)
        self.assertIn("-only-testing:Demo/testX", test)


@unittest.skipUnless(sys.platform == "darwin" and SCRIPT.exists(), "doctor tests require macOS")
class DoctorTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)
        self.ps = self.dir / "ps"
        self.ps.write_text("""#!/bin/sh
CMD='xcodebuild -project Doki.xcodeproj -destination platform=tvOS Simulator,id=A3FD875C-F0DC-4BCE-880D-C4F6680D3C97 build-for-testing'
case "$*" in
  *"-axo pid=,ppid=,command="*)
    echo "4242 1 $CMD"
    echo "5252 6262 $CMD"
    ;;
  *"-o command= -p 4242"*) echo "$CMD" ;;
  *"-o ppid= -p 4242"*) echo "1" ;;
  *"-o command= -p 5252"*) echo "$CMD" ;;
  *"-o ppid= -p 5252"*) echo "6262" ;;
  *"-o command= -p 6262"*) echo "bash /repo/scripts/tv-lane.sh --task X exec -- $CMD" ;;
  *"-o ppid= -p 6262"*) echo "1" ;;
  *) exit 0 ;;
esac
""")
        self.ps.chmod(0o755)
        self.env = os.environ.copy()
        self.env["DOKI_TV_LANE_PS"] = str(self.ps)
        self.env["DOKI_TV_LANE_LOCK"] = str(self.dir / "lane.lock")
        self.env["DOKI_TV_LANE_LOG"] = str(self.dir / "lane.log")
        for key in ("DOKI_TV_LANE_HELD", "DOKI_TV_LANE_PID", "DOKI_TV_LANE_MARKER"):
            self.env.pop(key, None)

    def tearDown(self):
        self.tmp.cleanup()

    def doctor(self, *args):
        return run([str(SCRIPT), "doctor", *args], self.dir, self.env)

    def test_doctor_flags_direct_xcodebuild_and_strict_fails(self):
        result = self.doctor()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("WARN", result.stdout)
        self.assertIn("outside lane", result.stdout)
        self.assertIn("ok: 5252", result.stdout)

        strict = self.doctor("--strict")
        self.assertEqual(strict.returncode, 1)


@unittest.skipUnless(sys.platform == "darwin" and (REPO / "scripts" / "mac-lane.sh").exists(),
                     "mac-lane.sh doctor requires macOS")
class MacLaneDoctorAndOptInTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.tmp.name)
        self.ps = self.dir / "ps"
        self.ps.write_text("""#!/bin/sh
CMD='xcodebuild -project Doki.xcodeproj -scheme DokiMac -destination platform=macOS,arch=arm64 build-for-testing'
case "$*" in
  *"-axo pid=,ppid=,command="*)
    echo "4242 1 $CMD"
    echo "5252 6262 $CMD"
    ;;
  *"-o command= -p 4242"*) echo "$CMD" ;;
  *"-o ppid= -p 4242"*) echo "1" ;;
  *"-o command= -p 5252"*) echo "$CMD" ;;
  *"-o ppid= -p 5252"*) echo "6262" ;;
  *"-o command= -p 6262"*) echo "bash /repo/scripts/mac-lane.sh --task X build" ;;
  *"-o ppid= -p 6262"*) echo "1" ;;
  *) exit 0 ;;
esac
""")
        self.ps.chmod(0o755)
        self.env = os.environ.copy()
        self.env["DOKI_MAC_LANE_PS"] = str(self.ps)
        self.env["DOKI_MAC_LANE_LOCK"] = str(self.dir / "mac-lane.lock")
        self.env["DOKI_MAC_LANE_LOG"] = str(self.dir / "mac-lane.log")
        for key in ("DOKI_MAC_LANE_HELD", "DOKI_MAC_LANE_PID", "DOKI_MAC_LANE_MARKER"):
            self.env.pop(key, None)

    def tearDown(self):
        self.tmp.cleanup()

    def test_mac_doctor_flags_direct_xcodebuild_and_strict_fails(self):
        mac_script = REPO / "scripts" / "mac-lane.sh"
        result = run([str(mac_script), "doctor"], self.dir, self.env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("WARN: 4242 outside lane", result.stdout)
        self.assertIn("ok: 5252", result.stdout)
        strict = run([str(mac_script), "doctor", "--strict"], self.dir, self.env)
        self.assertEqual(strict.returncode, 1)

    def test_opt_in_lists_stay_in_sync_with_code(self):
        result = run([sys.executable, str(REPO / "scripts" / "sync-opt-in-tests.py"), "--check"], REPO)
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)

    def test_resolve_default_simulator_prefers_newest_runtime_version(self):
        fake_bin = self.dir / "simbin"
        fake_bin.mkdir()
        xcrun = fake_bin / "xcrun"
        xcrun.write_text("""#!/bin/sh
if [ "$1" = "simctl" ] && [ "$2" = "list" ]; then
  cat <<'JSON'
{
  "devices": {
    "com.apple.CoreSimulator.SimRuntime.iOS-27-0": [
      {"udid": "11111111-1111-1111-1111-111111111111", "name": "iPhone 17", "state": "Shutdown", "isAvailable": true}
    ],
    "com.apple.CoreSimulator.SimRuntime.iOS-27-3": [
      {"udid": "22222222-2222-2222-2222-222222222222", "name": "iPhone 17", "state": "Shutdown", "isAvailable": true}
    ],
    "com.apple.CoreSimulator.SimRuntime.tvOS-27-0": [
      {"udid": "33333333-3333-3333-3333-333333333333", "name": "Apple TV 4K (3rd generation) (at 1080p)", "state": "Shutdown", "isAvailable": true}
    ],
    "com.apple.CoreSimulator.SimRuntime.tvOS-27-3": [
      {"udid": "44444444-4444-4444-4444-444444444444", "name": "Apple TV 4K (4th generation) (at 1080p)", "state": "Shutdown", "isAvailable": true},
      {"udid": "55555555-5555-5555-5555-555555555555", "name": "Apple TV 4K (3rd generation) (at 1080p)", "state": "Shutdown", "isAvailable": true}
    ]
  }
}
JSON
fi
""")
        xcrun.chmod(0o755)
        env = self.env.copy()
        env["PATH"] = f"{fake_bin}:{env.get('PATH', '')}"
        cmd = f"source '{REPO / 'scripts' / 'lib' / 'lane-common.sh'}'; resolve_default_simulator ios; resolve_default_simulator tvos"
        result = run(["/bin/bash", "-c", cmd], REPO, env)
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = [line.strip() for line in result.stdout.splitlines() if line.strip()]
        self.assertEqual(lines, [
            "22222222-2222-2222-2222-222222222222",
            "44444444-4444-4444-4444-444444444444",
        ])


if __name__ == "__main__":
    unittest.main()
