#!/usr/bin/env python3
"""Run explicit tvOS source research or a sustained playback plan, saving safe JSON evidence.

Build-for-testing first. This never imports candidates into the production catalog,
changes networking, runs a server, or considers one successful source a full pass.
"""
import argparse
import json
import hashlib
import math
import os
import signal
import pathlib
import plistlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--catalog', type=pathlib.Path, default=ROOT / 'App/SharedResources/maintained-sources.json')
plans = p.add_mutually_exclusive_group()
plans.add_argument('--plan', type=pathlib.Path, help='JSON cases: ruleID, titles, episode, seconds, optional fullEpisode or startupOnly')
plans.add_argument('--coverage', action='store_true', help='Five fixed subjects, two episodes each, 5 minutes; requires --source')
p.add_argument('--source', help='One stable source ID for a bounded observation batch')
p.add_argument('--simulator', required=True)
p.add_argument('--derived-data', type=pathlib.Path, default=ROOT / '.local/DerivedData', help='The isolated build-for-testing directory to read')
p.add_argument('--task', required=True)
p.add_argument('--phase', required=True)
p.add_argument('--allow-benchmark-dns', action='store_true', help='DEBUG only: existing transparent proxy uses benchmark DNS')
a = p.parse_args()
for value in (a.task, a.phase):
    if not re.fullmatch(r'[A-Za-z0-9_-]+', value):
        p.error('Task and phase must be safe path components')
devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', 'available', '--json']))['devices']
if not any('tvOS' in runtime and any(d['udid'] == a.simulator for d in entries) for runtime, entries in devices.items()):
    p.error('Choose an available tvOS simulator')
# Validate inputs before launching an app. Test input permits a larger research
# pool than the production catalog; production admission remains a separate step.
catalog = json.loads(a.catalog.read_text())
if not isinstance(catalog.get('rules'), list) or not catalog['rules']:
    p.error('Catalog has no rules')
if a.source:
    catalog['rules'] = [rule for rule in catalog['rules'] if rule.get('stableID') == a.source]
    if not catalog['rules']:
        p.error('Selected source ID does not exist in this catalog')
plan = None
if a.coverage:
    if not a.source:
        p.error('--coverage requires --source so a batch stays bounded')
    template = json.loads((ROOT / 'Sources/OnlineRules/Validation/coverage-template.json').read_text())
    plan = {'cases': [{'ruleID': a.source, 'titles': subject['titles'], 'episode': episode,
                       'seconds': template['seconds']} for subject in template['subjects'] for episode in subject['episodes']]}
elif a.plan:
    plan = json.loads(a.plan.read_text())
if plan is not None:
    if a.source:
        plan['cases'] = [sample for sample in plan.get('cases', []) if sample.get('ruleID') == a.source]
    if not plan.get('cases'):
        p.error('Plan has no matching cases')
    identities = {rule.get('stableID') for rule in catalog['rules']}
    for sample in plan['cases']:
        if sample.get('ruleID') not in identities:
            p.error('Planned source ID does not exist in the selected catalog')
        names = sample.get('titles')
        if not isinstance(names, list) or not names or any(not isinstance(name, str) or not name.strip() for name in names):
            p.error('Each case needs nonempty title strings')
        episode = sample.get('episode')
        seconds = sample.get('seconds')
        if isinstance(episode, bool) or not isinstance(episode, (int, float)) or not math.isfinite(episode) or episode < 0:
            p.error('Episode must be a finite nonnegative number')
        if isinstance(seconds, bool) or not isinstance(seconds, (int, float)) or not math.isfinite(seconds) or not 5 <= seconds <= 3600:
            p.error('Playback seconds must be between 5 and 3600')
        if not isinstance(sample.get('startupOnly', False), bool):
            p.error('startupOnly must be a boolean')
        if sample.get('startupOnly') and (sample.get('fullEpisode') or seconds > 10):
            p.error('startupOnly uses at most 10 seconds and cannot be a full episode')
        if sample.get('fullEpisode', False) not in (True, False):
            p.error('fullEpisode must be a boolean')
    if sum(sample['seconds'] + 105 for sample in plan['cases']) > 6900:
        p.error('Plan exceeds one bounded batch; select --source or split the plan')
folder = ROOT / '.local/artifacts' / a.task
folder.mkdir(parents=True, exist_ok=True)
result = folder / (a.phase + '.xcresult')
report = folder / (a.phase + '.json')
if result.exists() or report.exists():
    p.error('Phase already has evidence; choose a distinct phase or archive it explicitly')
if a.source:
    a.catalog = folder / (a.phase + '-catalog.json')
    a.catalog.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + '\n')
if plan is not None:
    a.plan = folder / (a.phase + '-plan.json')
    a.plan.write_text(json.dumps(plan, ensure_ascii=False, indent=2) + '\n')
products = a.derived_data.resolve() / 'Build/Products'
sources = list(products.glob('DokiTV_*.xctestrun'))
if not sources:
    p.error('Run build-for-testing first using docs/SETUP.md')
source = max(sources, key=lambda f: f.stat().st_mtime)
fingerprint = hashlib.sha256()
newest_source = 0.0
for directory in ('Packages/DokiCore/Sources', 'Packages/DokiPlayback/Sources'):
    for file in sorted((ROOT / directory).rglob('*.swift')):
        fingerprint.update(str(file.relative_to(ROOT)).encode()); fingerprint.update(file.read_bytes())
        newest_source = max(newest_source, file.stat().st_mtime)
player_source = ROOT / 'App/tvOS/Screens/Player/PlayerViewModel.swift'
fingerprint.update(player_source.read_bytes())
newest_source = max(newest_source, player_source.stat().st_mtime, (ROOT / 'project.yml').stat().st_mtime)
binary = products / 'Debug-appletvsimulator/Doki.app/Doki.debug.dylib'
if not binary.exists():
    binary = products / 'Debug-appletvsimulator/Doki.app/Doki'
if not binary.exists() or newest_source > binary.stat().st_mtime:
    p.error('Source code is newer than this app binary. Run build-for-testing in the selected --derived-data directory first')
values = {'DOKI_VALIDATION_IMPLEMENTATION': fingerprint.hexdigest()[:16], 'DOKI_LIVE_UI': '1', 'DOKI_ALLOW_BENCHMARK_DNS': '1' if a.allow_benchmark_dns else '0',
          'DOKI_VALIDATION_CATALOG': str(a.catalog.resolve()), 'DOKI_VALIDATION_REPORT': str(report)}
if a.plan:
    values['DOKI_VALIDATION_PLAN'] = str(a.plan.resolve())
def patch(value):
    if isinstance(value, dict):
        value = {k: patch(v) for k, v in value.items()}
        if 'EnvironmentVariables' in value:
            value['EnvironmentVariables'].update(values)
        return value
    if isinstance(value, list):
        return [patch(v) for v in value]
    if isinstance(value, str):
        return value.replace('__TESTROOT__', str(source.parent))
    return value
run = folder / (a.phase + '.xctestrun')
run.write_bytes(plistlib.dumps(patch(plistlib.loads(source.read_bytes()))))
method = 'testPlaybackMatrix' if a.plan else 'testCandidateSurvey'
cmd = ['xcodebuild', 'test-without-building', '-xctestrun', str(run), '-destination',
       'platform=tvOS Simulator,id=' + a.simulator, '-parallel-testing-enabled', 'NO',
       '-only-testing:DokiTVTests/SourceReliabilityLiveTests/' + method,
       '-resultBundlePath', str(result), '-test-timeouts-enabled', 'YES',
       '-default-test-execution-time-allowance', '7200', '-maximum-test-execution-time-allowance', '7200']
with (folder / (a.phase + '.log')).open('w') as log:
    try:
        process = subprocess.Popen(cmd, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        returncode = process.wait(timeout=7200)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
        subprocess.run(['xcrun', 'simctl', 'terminate', a.simulator, 'com.doki.tv'], stdout=log, stderr=log)
        print('Timed out; terminated this run and app. Partial JSON remains incomplete evidence', file=sys.stderr)
        sys.exit(1)
if report.exists():
    rows = json.loads(report.read_text())
    print(json.dumps({'phase': a.phase, 'samples': len(rows), 'successes': sum(r['success'] for r in rows),
                      'report': str(report), 'researchOnly': not bool(a.plan)}, ensure_ascii=False))
else:
    print('No report: check log; a skip or missing input is not a playback pass', file=sys.stderr)
    sys.exit(1)
sys.exit(returncode)
