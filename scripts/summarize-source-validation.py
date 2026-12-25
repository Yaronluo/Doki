#!/usr/bin/env python3
"""Aggregate real playback reports without upgrading short trials to stable sources."""
import argparse
from collections import defaultdict
from datetime import datetime, timedelta
import json
import pathlib
from zoneinfo import ZoneInfo


def summarize(rows):
    groups = defaultdict(list)
    unique = {}
    for row in rows:
        identity = (row['ruleID'], row.get('ruleFingerprint'), row.get('implementation'),
                    row.get('sourceSubjectID') or row['title'], row['episode'], row['timestamp'])
        if identity not in unique or row.get('stage') != 'in_progress':
            unique[identity] = row
    for row in unique.values():
        groups[(row['ruleID'], row.get('ruleFingerprint', 'unversioned'), row.get('implementation', 'unversioned'))].append(row)
    output = []
    for identity, samples in sorted(groups.items()):
        playback = [r for r in samples if r.get('stage') in ('played', 'playback_failed')]
        passed = [r for r in playback if r.get('success')]
        sustained = [r for r in passed if r.get('played', 0) >= 300 and r.get('stalledSeconds', 0) <= 5]
        by_title = defaultdict(set)
        for r in sustained:
            if r.get('seekPassed') is not True:
                continue
            by_title[r.get('sourceSubjectID') or r['title']].add(r['episode'])
        dates = [datetime.fromisoformat(r['timestamp'].replace('Z', '+00:00')) for r in sustained]
        span = max(dates) - min(dates) if dates else timedelta()
        peak = any(19 <= d.astimezone(ZoneInfo('Asia/Shanghai')).hour < 24 for d in dates)
        full = any(r.get('success') and r.get('reachedEnd') and r.get('duration', 0) > 600
                   and r.get('played', 0) >= r['duration'] - 5 for r in playback)
        coverage = sum(len(episodes) >= 2 for episodes in by_title.values()) >= 5
        # At least 3 distinct observation dates; a burst of retries is not 3 periods.
        observation = span >= timedelta(days=7) and len({d.astimezone(ZoneInfo('Asia/Shanghai')).date() for d in dates}) >= 3 and peak
        # Missing matches remain in the denominator and coverage is shown separately.
        rate = len(sustained) / len(samples) if samples else 0
        startup = bool(sustained) and sum(r.get('startup') is not None and r['startup'] <= 20 for r in sustained) / len(sustained) >= .95
        versioned = bool(identity[1]) and bool(identity[2]) and identity[1] != 'unversioned' and identity[2] != 'unversioned'
        stable = coverage and full and observation and rate >= .95 and startup and versioned
        output.append({'ruleID': identity[0], 'ruleFingerprint': identity[1], 'implementation': identity[2], 'source': samples[-1]['source'], 'samples': len(samples), 'lastObserved': max(r['timestamp'] for r in samples),
                       'shortPlaybackPasses': len(passed), 'fiveMinutePasses': len(sustained),
                       'fiveMinutePassRate': round(rate, 3), 'fullEpisodePassed': full,
                       'titlesWithTwoEpisodes': sum(len(v) >= 2 for v in by_title.values()),
                       'observationDays': round(span.total_seconds() / 86400, 2),
                       'peakTimeObserved': peak, 'qualification': 'verified' if stable else 'implemented_unverified',
                       'missing': [label for label, ok in [('five_titles_two_episodes', coverage),
                                   ('full_episode', full), ('seven_day_observation', observation),
                                   ('95_percent_five_minute_pass_rate', rate >= .95), ('startup_within_20_seconds', startup), ('versioned_evidence', versioned)] if not ok]})
    return output


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('reports', nargs='+', type=pathlib.Path)
    p.add_argument('--output', required=True, type=pathlib.Path)
    a = p.parse_args()
    root = pathlib.Path(__file__).resolve().parents[1]
    if not a.output.resolve().is_relative_to(root / '.local/artifacts'):
        p.error('Write validation artifacts only under .local/artifacts')
    rows = []
    for report in dict.fromkeys(r.resolve() for r in a.reports):
        rows.extend(json.loads(report.read_text()))
    groups = summarize(rows)
    latest = {}
    for group in groups:
        if group['ruleID'] not in latest or group['lastObserved'] > latest[group['ruleID']]['lastObserved']:
            latest[group['ruleID']] = group
    result = {'scope': 'tvOS simulator; observed samples only', 'sourceCount': len(latest), 'sources': groups}
    a.output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'sources': len(latest), 'versionGroups': len(groups), 'qualifiedLatestVersions': sum(r['qualification'] == 'verified' for r in latest.values())}))


if __name__ == '__main__':
    main()
