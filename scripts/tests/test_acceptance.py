"""Regression tests for false-green, stale evidence, and bounded execution."""
import argparse
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("acceptance", SCRIPTS / "acceptance.py")
qa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qa)
sys.modules.setdefault("acceptance", qa)
tour_spec = importlib.util.spec_from_file_location("ui_tour", SCRIPTS / "ui-tour.py")
tour = importlib.util.module_from_spec(tour_spec)
tour_spec.loader.exec_module(tour)


class ResultGateTests(unittest.TestCase):
    def tree(self, result="Passed"):
        return {"testNodes": [{"nodeType": "UI test bundle", "name": "DokiTVUITests", "children": [
            {"nodeType": "Test Case", "nodeIdentifier": "C/testA()",
             "nodeIdentifierURL": "test://com.apple.xcode/Doki/DokiTVUITests/C/testA", "result": result}]}]}

    def errors(self, result="Passed", code=0, expected=None, total=1):
        return qa.xctest_errors({"result": "Passed", "totalTestCount": total},
                                qa.test_cases(self.tree(result)), expected or ["DokiTVUITests/C/testA"], code)

    def test_reads_target_qualified_ids_from_real_xcode_shape(self):
        self.assertEqual(qa.test_cases(self.tree()), [{"id": "DokiTVUITests/C/testA", "result": "Passed"}])
        self.assertEqual(self.errors(), [])

    def test_zero_tests_and_count_disagreement_are_not_success(self):
        self.assertTrue(qa.xctest_errors({"result": "Passed", "totalTestCount": 0}, [], [], 0))
        self.assertTrue(self.errors(total=2))

    def test_required_skip_missing_case_and_driver_failure_block(self):
        self.assertTrue(self.errors("Skipped"))
        self.assertTrue(self.errors(expected=["DokiTVUITests/C/testOther"]))
        self.assertTrue(self.errors(code=65))

    def test_unknown_interrupted_expected_failure_block(self):
        for result in ("Failed", "Expected Failure", "Unknown", "Not Run", "Interrupted"):
            with self.subTest(result=result):
                self.assertTrue(self.errors(result))

    def test_selector_boundaries_do_not_match_a_different_case(self):
        self.assertFalse(qa.selection_matches("Target/C/testA", "Target/C/testAB"))
        self.assertTrue(qa.selection_matches("Target/C", "Target/C/testA"))

    def test_profile_selectors_still_exist_in_repository(self):
        for selectors in qa.PROFILES.values():
            for selector in selectors:
                target, cls, method = selector.split("/")
                folder = "tvOSUITests" if target == "DokiTVUITests" else "tvOSTests"
                source = (qa.ROOT / "App" / folder / (cls + ".swift")).read_text()
                self.assertIn("func " + method + "(", source, selector)

    def test_shared_components_expand_to_consumers(self):
        self.assertIn("preview", qa.profiles_for(["App/tvOS/Components/PosterPreviewWall.swift"]))
        self.assertIn("focus", qa.profiles_for(["App/tvOS/Adapters/TVContentWall.swift"]))
        self.assertIn("ui", qa.profiles_for(["App/tvOS/Views/CatalogView.swift"]))
        self.assertIn("cache", qa.profiles_for(["App/tvOS/CatalogLibraryModel.swift"]))
        self.assertEqual(qa.profiles_for(["docs/SETUP.md"]), {"docs"})

    def test_platform_defaults_follow_the_profile_owner(self):
        path = "App/iOS/Player/IOSPlayerScreen.swift"
        plan = {"schema": 2, "paths": [path, "App/tvOS/Views/CatalogView.swift"], "lanes": ["ios", "tv"]}
        self.assertEqual(qa.default_selectors(plan, qa.profiles_for(plan["paths"])), set())
        plan["paths"].append("App/tvOS/Adapters/TVContentWall.swift")
        self.assertEqual(qa.default_selectors(plan, qa.profiles_for(plan["paths"])), set(qa.PROFILES["focus"]))

    def test_live_plan_detects_app_and_shared_paths_without_adding_fixture_tests(self):
        plan = {"schema": 2, "paths": [], "lanes": ["ios"], "live": ["account:ios"]}
        items = qa.live_items(plan, ["Packages/DokiCore/Sources/DokiCore/DirectTMDB.swift",
                                    "App/tvOS/Screens/Player/PlayerSourceMenu.swift",
                                    "Packages/DokiCore/Tests/DirectDanmaku.swift"])
        self.assertEqual({item["id"] for item in items}, {"live-account-ios", "live-artwork-ios", "live-playback-tv"})
        self.assertEqual([item["test"] for item in items if item["test"]], [qa.LIVE_TV_TESTS["playback"]])

    def test_live_dispatch_enables_live_mode_and_runs_only_one_matching_smoke(self):
        plan = {"schema": 2, "paths": [], "lanes": ["tv"], "profiles": ["player"],
                "live": ["danmaku:tv", "playback:tv"], "tests": qa.PROFILES["player"]}
        args = argparse.Namespace(task="TEST", live=True, lane="tv", device=None, timeout=None, skip_build=True)
        with patch.object(qa, "load", return_value=plan), patch.object(qa, "changed_paths", return_value=[]), \
                patch.object(qa, "task_dir", return_value=Path("/unused")), patch.object(qa, "run_command") as run:
            run.return_value = False
            self.assertFalse(qa.run_tests(args))
        call = run.call_args.args[0]
        self.assertEqual(call.kind, "live-app")
        self.assertEqual(call.timeout, 420)
        self.assertEqual(call.command[:2], ["env", "TEST_RUNNER_DOKI_LIVE_UI=1"])
        self.assertEqual(call.command[-3:], ["--skip-build", "--", "-only-testing:" + qa.LIVE_TV_TESTS["playback"]])


class PlanScopeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.directory = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_touch_paths_are_normalized_and_must_stay_inside_repository(self):
        with patch.object(qa, "ROOT", self.directory):
            (self.directory / "scripts").mkdir()
            (self.directory / "scripts" / "a.py").write_text("x")
            self.assertEqual(qa.normalize_scope_paths([str(self.directory / "scripts/a.py")]),
                             {"scripts/a.py"})
            self.assertEqual(qa.normalize_scope_paths(["scripts/a.py", "scripts/../scripts/a.py"]),
                             {"scripts/a.py"})
            with self.assertRaisesRegex(ValueError, "inside the repository"):
                qa.normalize_scope_paths([str(self.directory.parent / "outside.py")])

    def test_plan_touch_prepopulates_profiles_lanes_and_host_tests(self):
        args = argparse.Namespace(
            task="TEST", profile=["tooling"], test=[], lane=["mac"], live=[],
            touch=["scripts/acceptance.py"], expect="expected", repro="reproduced")
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "changed_paths", return_value=[]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.make_plan(args), 0)
        plan = json.loads((self.directory / "plan.json").read_text())
        self.assertIn("scripts/acceptance.py", plan["paths"])
        self.assertIn("tooling", plan["profiles"])
        self.assertEqual(plan["lanes"], ["mac"])
        self.assertTrue(plan["host_tests"])
        self.assertEqual(plan["expectation"], "expected")

    def test_amend_infers_shared_playback_scope_and_keeps_original_expectation(self):
        base = {"schema": 2, "task": "TEST", "paths": [], "profiles": ["docs"],
                "requested_profiles": ["ui"], "lanes": ["mac"], "live": [], "tests": [],
                "host_tests": False, "manual": [], "expectation": "original", "reproduction": "original"}
        qa.save(self.directory / "plan.json", base)
        args = argparse.Namespace(
            task="TEST", profile=[], test=[], lane=["tv"], live=[],
            touch=["Packages/DokiAppCore/Sources/DokiAppCore/AppModelPlayback.swift"],
            note="shared playback path found during implementation")
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "changed_paths", return_value=[]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.amend_plan(args), 0)
        plan = json.loads((self.directory / "plan.json").read_text())
        self.assertEqual(plan["expectation"], "original")
        self.assertEqual(plan["reproduction"], "original")
        self.assertIn("logic", plan["profiles"])
        self.assertIn("player", plan["profiles"])
        self.assertIn("DokiTVUITests/PlayerFlowUITests/testNativePauseResumeAndExit", plan["tests"])
        self.assertIn("live-playback-tv", {item["id"] for item in qa.live_items(plan, plan["paths"])})
        self.assertEqual(plan["amendments"][0]["note"], "shared playback path found during implementation")

        args.touch = ["scripts/acceptance.py"]
        args.note = "tooling path"
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "changed_paths", return_value=[]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.amend_plan(args), 0)
        plan = json.loads((self.directory / "plan.json").read_text())
        self.assertIn("tooling", plan["profiles"])
        self.assertTrue(plan["host_tests"])
        self.assertEqual(len(plan["amendments"]), 2)


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.directory = Path(self.tmp.name)
        self.plan = {"task": "TEST", "profiles": ["tooling"], "paths": ["scripts/a.py"],
                     "tests": [], "host_tests": True, "manual": []}

    def tearDown(self):
        self.tmp.cleanup()

    def record(self, status="passed", fingerprint="current", stamp="1", **values):
        row = {"kind": "unittest", "status": status, "fingerprint": fingerprint,
               "time": stamp, "command": ["python", "tests"], "log": "run.log"} | values
        qa.save(self.directory / "runs" / (stamp + ".json"), row)

    def check(self):
        return qa.check_plan(self.directory, self.plan, "current", ["scripts/a.py"])

    def test_missing_and_stale_runs_cannot_close_task(self):
        self.assertEqual(self.check()["status"], "implemented_unverified")
        self.record(fingerprint="old")
        self.assertEqual(self.check()["status"], "implemented_unverified")

    def test_current_host_tests_close_tooling_scope(self):
        self.record()
        self.assertEqual(self.check()["status"], "verified")

    def test_latest_failure_is_not_hidden_by_previous_pass(self):
        self.record()
        self.record(status="failed", stamp="2")
        self.assertEqual(self.check()["status"], "implemented_unverified")

    def test_equivalent_rerun_resolves_failure_and_keeps_history(self):
        self.record(status="failed")
        self.record(stamp="2")
        result = self.check()
        self.assertEqual(result["status"], "verified")
        self.assertEqual(result["attempts"], 2)

    def test_unrelated_green_does_not_hide_failure(self):
        self.record(status="failed")
        self.record(stamp="2", command=["python", "unrelated"])
        self.assertIn("unresolved failed attempts", " ".join(self.check()["errors"]))

    def test_new_implementation_scope_requires_plan_update(self):
        self.record()
        result = qa.check_plan(self.directory, self.plan, "current", ["App/tvOS/Adapters/TVContentWall.swift"])
        self.assertIn("new scope requires profiles", " ".join(result["errors"]))

    def test_deleting_ui_manual_items_cannot_bypass_review(self):
        self.plan.update(profiles=["ui"], paths=[], host_tests=False)
        result = qa.check_plan(self.directory, self.plan, "current", [])
        self.assertIn("manual review missing/failed: screens", result["errors"])
        self.assertIn("manual review missing/failed: remote", result["errors"])

    def test_ios_ui_requires_its_own_selector(self):
        path = "App/iOS/Screens/IOSDiscoveryDestinations.swift"
        self.plan.update(schema=2, profiles=["ui"], paths=[path], lanes=["ios"], live=[], host_tests=False,
                         tests=["DokiTVUITests/C/testA"])
        result = qa.check_plan(self.directory, self.plan, "current", [path])
        self.assertIn("ios UI changes require a targeted --test selector", result["errors"])

    def test_live_review_rejects_fixture_and_reports_blocked_until_current_live_pass(self):
        self.plan.update(schema=2, lanes=[], live=["sync:mac"])
        qa.save(self.directory / "plan.json", self.plan)
        self.record()
        (self.directory / "observed.log").write_text("synthetic observation")
        args = argparse.Namespace(task="TEST", item="live-sync-mac", run="runs/1.json", result="passed",
                                  evidence=["observed.log"], note="synthetic review", at=[])
        with patch.object(qa, "task_dir", return_value=self.directory), patch.object(qa, "fingerprint", return_value="current"), \
                patch.object(qa, "changed_paths", return_value=[]), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.check()["live"][args.item]["result"], "pending")
            with self.assertRaisesRegex(ValueError, "live-app run"):
                qa.review(args)
            qa.review(argparse.Namespace(**(vars(args) | {"result": "blocked", "run": None, "evidence": []})))
            self.assertEqual(self.check()["live"][args.item]["result"], "blocked")
            self.assertEqual(self.check()["status"], "implemented_unverified")
            self.record(stamp="2", kind="live-app")
            args.run = "runs/2.json"
            qa.review(args)
            self.assertEqual(self.check()["live"][args.item]["result"], "passed")
            self.assertEqual(self.check()["status"], "verified")

    def test_changed_review_evidence_invalidates_review(self):
        screenshot = self.directory / "screen.png"
        screenshot.write_bytes(b"synthetic image")
        run = self.directory / "runs/1.json"
        self.record()
        self.plan["manual"] = [{"id": "custom", "media": "image"}]
        proof = qa.file_proof(self.directory, "screen.png")
        qa.save(self.directory / "reviews/1.json", {"item": "custom", "fingerprint": "current",
                "result": "passed", "time": "2", "files": [proof], "run": qa.file_proof(self.directory, str(run))})
        self.assertEqual(self.check()["status"], "verified")
        screenshot.write_bytes(b"replaced image")
        self.assertEqual(self.check()["status"], "implemented_unverified")

    def test_evidence_symlink_cannot_escape_task(self):
        other = self.directory / "outside"
        other.mkdir()
        (other / "file").write_text("data")
        task = self.directory / "task"
        task.mkdir()
        (task / "link").symlink_to(other, target_is_directory=True)
        with self.assertRaises(ValueError):
            qa.file_proof(task, "link/file")

    def test_fingerprint_changes_for_sources_but_not_handoff_markdown(self):
        (self.directory / "a.py").write_text("first")
        (self.directory / "handoff.md").write_text("first")
        with patch.object(qa, "ROOT", self.directory), patch.object(qa, "git", return_value=b"a.py\0handoff.md\0"):
            before = qa.fingerprint()
            (self.directory / "handoff.md").write_text("second")
            self.assertEqual(before, qa.fingerprint())
            (self.directory / "a.py").write_text("second")
            self.assertNotEqual(before, qa.fingerprint())

    def test_host_zero_tests_skips_and_timeout_cannot_pass(self):
        cases = [("print('Ran 0 tests in 0.0s\\n\\nOK')", "unittest"),
                 ("print('Ran 1 test in 0.0s\\n\\nOK (skipped=1)')", "unittest"),
                 ("print('Ran 1 test in 0.0s\\n\\nOK (expected failures=1)')", "unittest"),
                 ("import time; time.sleep(30)", "command")]
        with contextlib.redirect_stdout(io.StringIO()), patch.object(qa, "task_dir", return_value=self.directory), patch.object(qa, "fingerprint", return_value="current"):
            for code, kind in cases:
                args = argparse.Namespace(task="TEST", command=[sys.executable, "-c", code], kind=kind, timeout=1)
                self.assertEqual(qa.run_command(args), 1)

    def test_fixture_log_mentions_of_skips_do_not_change_actual_summary(self):
        code = "print('skipped=1 is a fixture\\nRan 2 tests in 0.0s\\n\\nOK')"
        with contextlib.redirect_stdout(io.StringIO()), patch.object(qa, "task_dir", return_value=self.directory), patch.object(qa, "fingerprint", return_value="current"):
            args = argparse.Namespace(task="TEST", command=[sys.executable, "-c", code], kind="unittest", timeout=5)
            self.assertEqual(qa.run_command(args), 0)

    def test_motion_review_requires_recording_and_time_points(self):
        self.plan.update(profiles=["focus"], manual=qa.manual_requirements(["focus"]))
        qa.save(self.directory / "plan.json", self.plan)
        self.record()
        (self.directory / "image.png").write_bytes(b"synthetic")
        args = argparse.Namespace(task="TEST", item="motion", run="runs/1.json", result="passed",
                                  evidence=["image.png"], note="synthetic review", at=[])
        with patch.object(qa, "task_dir", return_value=self.directory), patch.object(qa, "fingerprint", return_value="current"):
            with self.assertRaisesRegex(ValueError, "recording"):
                qa.review(args)


@unittest.skipUnless(sys.platform == "darwin", "lane integration requires lockf")
class VerifyIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "scripts" / "lib").mkdir(parents=True)
        for filename in ("acceptance.py", "tv-lane.sh"):
            (self.root / "scripts" / filename).write_bytes((SCRIPTS / filename).read_bytes())
        (self.root / "scripts" / "lib" / "lane-common.sh").write_bytes(
            (SCRIPTS / "lib" / "lane-common.sh").read_bytes()
        )
        (self.root / "scripts/tv-lane.sh").chmod(0o755)
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
        (self.root / ".gitignore").write_text(".local/\nbin/\n")
        subprocess.run(["git", "add", "."], cwd=self.root, check=True)
        subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                        "commit", "-qm", "synthetic"], cwd=self.root, check=True)
        binary = self.root / "bin"
        binary.mkdir()
        xcode = binary / "xcodebuild"
        xcode.write_text("#!/usr/bin/env python3\nimport pathlib, sys\n"
                         "a=sys.argv\n"
                         "if '-resultBundlePath' in a: pathlib.Path(a[a.index('-resultBundlePath')+1]).mkdir(parents=True)\n"
                         "pathlib.Path('.local/DerivedData').mkdir(parents=True, exist_ok=True)\n")
        xcrun = binary / "xcrun"
        xcrun.write_text("#!/usr/bin/env python3\nimport json, os, sys\n"
                        "if 'list' in sys.argv: print('Apple TV (A3FD875C-F0DC-4BCE-880D-C4F6680D3C97)')\n"
                        "elif 'summary' in sys.argv: print(json.dumps({'result':'Passed','totalTestCount':int(os.environ.get('COUNT','1'))}))\n"
                        "elif 'tests' in sys.argv: print(json.dumps({'testNodes':[{'nodeType':'Test Case',"
                        "'nodeIdentifierURL':'test://com.apple.xcode/Doki/DokiTVTests/C/testA',"
                        "'result':os.environ.get('CASE_RESULT','Passed')}]}))\n")
        for tool in (xcode, xcrun):
            tool.chmod(0o755)
        self.env = os.environ.copy()
        for key in ("DOKI_TV_LANE_PID", "DOKI_TV_LANE_HELD", "DOKI_TV_LANE_MARKER"):
            self.env.pop(key, None)
        self.env.update(PATH=str(binary) + os.pathsep + self.env["PATH"],
                        DOKI_TV_LANE_LOCK=str(self.root / ".local/lane.lock"),
                        DOKI_TV_LANE_LOG=str(self.root / ".local/lane.log"))
        (self.root / ".local/DerivedData/Build/Products/Debug-appletvsimulator/Doki.app").mkdir(parents=True)

    def tearDown(self):
        self.tmp.cleanup()

    def verify(self, *options):
        return subprocess.run(["bash", str(self.root / "scripts/tv-lane.sh"), "--task", "TEST", "verify", *options,
                               "--", "-only-testing:DokiTVTests/C/testA"], cwd=self.root,
                              env=self.env, text=True, capture_output=True, timeout=20)

    def test_success_is_recorded_and_zero_or_skipped_tests_fail(self):
        self.assertEqual(self.verify().returncode, 0)
        self.env["COUNT"] = "0"
        self.assertNotEqual(self.verify().returncode, 0)
        self.env["COUNT"] = "1"
        self.env["CASE_RESULT"] = "Skipped"
        self.assertNotEqual(self.verify().returncode, 0)
        self.assertEqual(len(list((self.root / ".local/artifacts/TEST/runs").glob("*.json"))), 3)

    def test_skip_build_refuses_changed_sources(self):
        self.assertEqual(self.verify().returncode, 0)
        (self.root / "App" / "iOS").mkdir(parents=True)
        (self.root / "App" / "iOS" / "Unrelated.swift").write_text("changed")
        unrelated = self.verify("--skip-build")
        self.assertEqual(unrelated.returncode, 0, unrelated.stderr)

        (self.root / "App" / "tvOS").mkdir(parents=True)
        (self.root / "App" / "tvOS" / "Changed.swift").write_text("changed")
        result = self.verify("--skip-build")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("current tv implementation", result.stderr)

    def test_signal_leaves_failed_run_and_stops_child(self):
        pid_file = self.root / ".local/child.pid"
        code = "import os,time,pathlib; pathlib.Path(" + repr(str(pid_file)) + ").write_text(str(os.getpid())); time.sleep(30)"
        process = subprocess.Popen([sys.executable, str(self.root / "scripts/acceptance.py"), "run", "SIGNAL",
                                    "--", sys.executable, "-c", code], cwd=self.root, env=self.env,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            deadline = time.monotonic() + 5
            while not pid_file.exists() and time.monotonic() < deadline:
                time.sleep(0.02)
            self.assertTrue(pid_file.exists())
            records = list((self.root / ".local/artifacts/SIGNAL/runs").glob("*.json"))
            self.assertEqual(json.loads(records[0].read_text())["status"], "in_progress")
            child = int(pid_file.read_text())
            process.terminate()
            process.communicate(timeout=8)
            self.assertEqual(json.loads(records[0].read_text())["returncode"], 130)
            with self.assertRaises(ProcessLookupError):
                os.kill(child, 0)
        finally:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)


class TourTests(unittest.TestCase):
    def test_direct_tour_without_lane_is_rejected(self):
        env = os.environ.copy()
        env.pop("DOKI_TV_LANE_HELD", None)
        result = subprocess.run(["bash", str(SCRIPTS / "run-ui-tour.sh"), "Target/C/testA", "unused"],
                                env=env, capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 2)
        self.assertIn("tv-lane", result.stderr)

    def test_screenshot_failure_stops_test_and_records_failed_tour(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            env = {"DOKI_TV_LANE_HELD": "1", "DOKI_TV_LANE_PID": "123", "DOKI_TASK": "TEST", "DOKI_TV_DEVICE": "synthetic"}
            class Process:
                args = ["synthetic"]
                def wait(self, **kwargs): return 0
                def poll(self): return None
            stopped = []
            with patch.dict(os.environ, env), patch.object(sys, "argv", ["tour", "Target/C/testA", str(directory / "shots"), "0", "1", "0.1"]), \
                 patch.object(tour, "task_dir", return_value=directory), patch.object(tour, "fingerprint", return_value="current"), \
                 patch.object(tour.subprocess, "Popen", return_value=Process()), \
                 patch.object(tour.subprocess, "run", return_value=argparse.Namespace(returncode=1)), \
                 patch.object(tour, "stop_group", side_effect=lambda p: stopped.append(p)):
                self.assertEqual(tour.main(), 1)
            self.assertTrue(stopped)
            report = json.loads((directory / "shots/tour.json").read_text())
            self.assertEqual(report["status"], "failed")
            self.assertIn("screenshot failed", " ".join(report["errors"]))


class ScopedAndTargetedTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.directory = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_scoped_fingerprint_isolates_unrelated_platforms_and_tracks_package_deps(self):
        files = [
            "App/iOS/IOSRoot.swift",
            "App/tvOS/TVRoot.swift",
            "App/macOS/MacRoot.swift",
            "Packages/DokiCore/Sources/DokiCore/Core.swift",
            "Packages/DokiAppCore/Sources/DokiAppCore/App.swift",
        ]
        for rel in files:
            p = self.directory / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text("v1")
        listed = "\0".join(files).encode() + b"\0"
        with patch.object(qa, "ROOT", self.directory), patch.object(qa, "git", return_value=listed):
            tv0 = qa.fingerprint("tv")
            mac0 = qa.fingerprint("mac")
            ios0 = qa.fingerprint("ios")
            core0 = qa.fingerprint("pkg:DokiCore")
            appcore0 = qa.fingerprint("pkg:DokiAppCore")
            danmaku0 = qa.fingerprint("pkg:DokiDanmaku")

            (self.directory / "App/iOS/IOSRoot.swift").write_text("v2")
            self.assertNotEqual(qa.fingerprint("ios"), ios0)
            self.assertEqual(qa.fingerprint("tv"), tv0)
            self.assertEqual(qa.fingerprint("mac"), mac0)
            self.assertEqual(qa.fingerprint("pkg:DokiAppCore"), appcore0)

            (self.directory / "Packages/DokiCore/Sources/DokiCore/Core.swift").write_text("v2")
            self.assertNotEqual(qa.fingerprint("pkg:DokiCore"), core0)
            self.assertNotEqual(qa.fingerprint("pkg:DokiAppCore"), appcore0)
            self.assertNotEqual(qa.fingerprint("tv"), tv0)
            self.assertNotEqual(qa.fingerprint("mac"), mac0)
            self.assertEqual(qa.fingerprint("pkg:DokiDanmaku"), danmaku0)

    def test_targeted_plan_avoids_profile_bloat_and_infers_swift_packages(self):
        args = argparse.Namespace(
            task="T-TARGETED", mode="targeted", full=False, profile=[], test=[], lane=[], live=[],
            skip_live=["playback:tv:仅改菜单样式，未改源解析"],
            touch=["Packages/DokiCore/Sources/DokiCore/Model.swift",
                   "App/tvOS/Screens/Player/PlayerSourceMenu.swift"],
            expect="expected", repro="repro")
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "changed_paths", return_value=[]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.make_plan(args), 0)
        plan = json.loads((self.directory / "plan.json").read_text())
        self.assertEqual(plan["schema"], 4)
        self.assertEqual(plan["mode"], "targeted")
        self.assertEqual(plan["tests"], [])
        self.assertEqual(
            plan["swift_packages"],
            ["Packages/DokiAppCore", "Packages/DokiCore", "Packages/DokiPlayback", "Packages/DokiUI"],
        )
        self.assertEqual(qa.live_items(plan, plan["paths"]), [])

    def test_scoped_run_and_review_survive_unrelated_platform_edits(self):
        plan = {"schema": 3, "mode": "targeted", "task": "T-SCOPE", "profiles": ["ui"],
                "paths": ["App/tvOS/Views/TVSampleView.swift"], "lanes": ["tv"], "live": [],
                "tests": ["DokiTVUITests/Sample/testA"], "swift_packages": [], "host_tests": False, "manual": []}
        qa.save(self.directory / "plan.json", plan)
        (self.directory / "shot.png").write_bytes(b"png")
        run_row = {"kind": "xctest", "status": "passed", "fingerprint": "fp-tv-only",
                   "scope": "tv", "scope_fingerprint": "tv-fp-1", "time": "1",
                   "tests": [{"id": "DokiTVUITests/Sample/testA", "result": "Passed"}], "log": "r.log"}
        qa.save(self.directory / "runs/r1.json", run_row)
        proof = qa.file_proof(self.directory, "shot.png")
        run_proof = qa.file_proof(self.directory, "runs/r1.json")
        for item in ("screens", "remote", "states", "appearance"):
            qa.save(self.directory / f"reviews/{item}.json", {
                "item": item, "fingerprint": "fp-tv-only", "scope": "tv", "scope_fingerprint": "tv-fp-1",
                "result": "passed", "time": "2", "files": [proof], "run": run_proof})

        def fake_fp(scope=None):
            return "tv-fp-1" if scope == "tv" else "fp-after-ios-edit"

        with patch.object(qa, "fingerprint", side_effect=fake_fp):
            report = qa.check_plan(self.directory, plan, "fp-after-ios-edit", ["App/tvOS/Views/TVSampleView.swift"])
            self.assertEqual(report["status"], "verified", report["errors"])
            # Now simulate tvOS changing: tv-fp-1 no longer matches tv-fp-2 -> invalidated!
            with patch.object(qa, "fingerprint", side_effect=lambda s=None: "tv-fp-2" if s == "tv" else "fp-after-tv-edit"):
                stale = qa.check_plan(self.directory, plan, "fp-after-tv-edit", ["App/tvOS/Views/TVSampleView.swift"])
                self.assertEqual(stale["status"], "implemented_unverified")

    def test_diagnostic_runs_and_narrower_xctest_rerun_resolution(self):
        plan = {"schema": 3, "mode": "targeted", "task": "T-RES", "profiles": ["logic"],
                "paths": ["App/tvOS/Logic.swift"], "lanes": ["tv"], "live": [],
                "tests": ["DokiTVTests/C/testA"], "swift_packages": [], "host_tests": False, "manual": []}
        # Diagnostic failure does not block; diagnostic pass does not satisfy required test.
        qa.save(self.directory / "runs/d1.json", {
            "kind": "xctest", "status": "failed", "diagnostic": True, "fingerprint": "cur", "time": "1",
            "tests": [{"id": "DokiTVTests/C/testB", "result": "Failed"}]})
        qa.save(self.directory / "runs/d2.json", {
            "kind": "xctest", "status": "passed", "diagnostic": True, "fingerprint": "cur", "time": "2",
            "tests": [{"id": "DokiTVTests/C/testA", "result": "Passed"}]})
        self.assertEqual(qa.check_plan(self.directory, plan, "cur", ["App/tvOS/Logic.swift"])["status"],
                         "implemented_unverified")

        # Broad run failed on testB, then narrower rerun passes testA and testB -> resolved!
        qa.save(self.directory / "runs/x1.json", {
            "kind": "xctest", "status": "failed", "fingerprint": "cur", "time": "3",
            "expected": ["DokiTVTests/C"],
            "tests": [{"id": "DokiTVTests/C/testA", "result": "Passed"},
                      {"id": "DokiTVTests/C/testB", "result": "Failed"}]})
        qa.save(self.directory / "runs/x2.json", {
            "kind": "xctest", "status": "passed", "fingerprint": "cur", "time": "4",
            "expected": ["DokiTVTests/C/testA"],
            "tests": [{"id": "DokiTVTests/C/testA", "result": "Passed"}]})
        still_unresolved = qa.check_plan(self.directory, plan, "cur", ["App/tvOS/Logic.swift"])
        self.assertIn("unresolved failed attempts", " ".join(still_unresolved["errors"]))

        qa.save(self.directory / "runs/x3.json", {
            "kind": "xctest", "status": "passed", "fingerprint": "cur", "time": "5",
            "expected": ["DokiTVTests/C/testB"],
            "tests": [{"id": "DokiTVTests/C/testB", "result": "Passed"}]})
        resolved = qa.check_plan(self.directory, plan, "cur", ["App/tvOS/Logic.swift"])
        self.assertEqual(resolved["status"], "verified", resolved["errors"])

    def test_pure_package_logic_closes_via_swift_packages(self):
        plan = {"schema": 3, "mode": "targeted", "task": "T-PKG", "profiles": ["logic"],
                "paths": ["Packages/DokiCore/Sources/DokiCore/A.swift"], "lanes": [], "live": [],
                "tests": [], "swift_packages": ["Packages/DokiCore"], "host_tests": False, "manual": []}
        # Filtered swift test is insufficient to close the package gate.
        qa.save(self.directory / "runs/s1.json", {
            "kind": "swift-test", "status": "passed", "package": "DokiCore", "filtered": True,
            "fingerprint": "cur", "time": "1"})
        self.assertEqual(qa.check_plan(self.directory, plan, "cur", plan["paths"])["status"],
                         "implemented_unverified")
        qa.save(self.directory / "runs/s2.json", {
            "kind": "swift-test", "status": "passed", "package": "DokiCore", "filtered": False,
            "fingerprint": "cur", "time": "2"})
        self.assertEqual(qa.check_plan(self.directory, plan, "cur", plan["paths"])["status"],
                         "verified")

    def test_tv_scope_tracks_shared_ech_and_metal_shader(self):
        files = [
            "App/AppleShared/Shaders/DokiCelReveal.metal",
            "App/AppleShared/Adapters/ECHTransport.swift",
        ]
        for rel in files:
            p = self.directory / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text("v1")
        listed = "\0".join(files).encode() + b"\0"
        with patch.object(qa, "ROOT", self.directory), patch.object(qa, "git", return_value=listed):
            fp0 = qa.fingerprint("tv")
            (self.directory / files[0]).write_text("v2")
            fp1 = qa.fingerprint("tv")
            self.assertNotEqual(fp0, fp1)

    def test_swift_test_parser_sums_xctest_and_swift_testing_outputs(self):
        code = (
            "print('Executed 12 tests, with 0 failures (0 unexpected) in 0.1s\\n"
            "Executed 8 tests, with 0 failures (0 unexpected) in 0.1s\\n"
            "Test run with 35 tests in 4 suites passed after 0.2 seconds.')"
        )
        with contextlib.redirect_stdout(io.StringIO()), \
                patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "fingerprint", return_value="current"):
            args = argparse.Namespace(
                task="TEST", command=[sys.executable, "-c", code],
                kind="swift-test", timeout=5, scope="pkg:DokiCore", package_name="DokiCore"
            )
            self.assertEqual(qa.run_command(args), 0)
        run_files = list((self.directory / "runs").glob("host-*.json"))
        self.assertEqual(json.loads(run_files[0].read_text())["total"], 55)

    def test_schema4_mac_ui_uses_single_visual_review_and_accepts_record_cua(self):
        args = argparse.Namespace(
            task="MAC-UI", mode="targeted", full=False, refactor=False,
            profile=[], test=[], lane=["mac"], live=[], skip_live=[],
            touch=["App/macOS/Screens/MacCatalogView.swift"],
            expect="mac catalog polish", repro="before screenshot",
        )
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "changed_paths", return_value=[]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.make_plan(args), 0)
        plan = json.loads((self.directory / "plan.json").read_text())
        items = qa.review_items(plan, plan["profiles"], plan["paths"])
        self.assertEqual(set(items), {"visual"})
        self.assertIn("macOS", items["visual"]["description"])
        self.assertNotIn("remote", items)

        shot = self.directory / "mac-catalog.png"
        shot.write_bytes(b"png-bytes")
        cua_args = argparse.Namespace(
            task="MAC-UI", lane="mac", status="passed",
            evidence=["mac-catalog.png"], note="cua-driver background check passed", diagnostic=False,
        )
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "fingerprint", return_value="mac-fp"), \
                patch.object(qa, "git", return_value=b"deadbeef\n"), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.record_cua(cua_args), 0)
        cua_run = next((self.directory / "runs").glob("cua-*.json")).name
        rev_args = argparse.Namespace(
            task="MAC-UI", item="visual", run=f"runs/{cua_run}", result="passed",
            evidence=["mac-catalog.png"], note="verified light/dark via cua-driver", at=[],
        )
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "fingerprint", return_value="mac-fp"), \
                patch.object(qa, "changed_paths", return_value=plan["paths"]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.review(rev_args), 0)
            report = qa.check_plan(self.directory, plan, "mac-fp", plan["paths"])
        self.assertEqual(report["status"], "verified", report["errors"])

    def test_refactor_plan_suppresses_visual_and_playback_gates(self):
        args = argparse.Namespace(
            task="REFACTOR", mode="targeted", full=False, refactor=True,
            profile=[], test=["DokiMacTests/BrowseModelTests"], lane=["mac"], live=[], skip_live=[],
            touch=["App/macOS/Player/MacPlayerScreen.swift"],
            expect="file split only", repro="n/a",
        )
        with patch.object(qa, "task_dir", return_value=self.directory), \
                patch.object(qa, "changed_paths", return_value=[]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(qa.make_plan(args), 0)
        plan = json.loads((self.directory / "plan.json").read_text())
        self.assertEqual(qa.review_items(plan, plan["profiles"], plan["paths"]), {})
        qa.save(self.directory / "runs/x1.json", {
            "kind": "xctest", "status": "passed", "fingerprint": "cur", "time": "1",
            "scope": "mac", "scope_fingerprint": "cur",
            "tests": [{"id": "DokiMacTests/BrowseModelTests/testOne", "result": "Passed"}],
        })
        with patch.object(qa, "fingerprint", return_value="cur"):
            report = qa.check_plan(self.directory, plan, "cur", plan["paths"])
        self.assertEqual(report["status"], "verified", report["errors"])


if __name__ == "__main__":
    unittest.main()
