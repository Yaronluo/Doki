#!/usr/bin/env python3
"""Provision only three allowlisted API fields into an installed TV simulator app."""
import argparse, json, os, subprocess
from pathlib import Path
root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('udid', help='Explicit tvOS simulator UDID')
args = parser.parse_args()
# Reject device identifiers that are not tvOS simulators before any file write.
devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '--json']))['devices']
if not any(d['udid'] == args.udid for runtime, entries in devices.items() if 'tvOS' in runtime for d in entries):
    raise SystemExit('Expected an existing tvOS simulator; no device was modified.')
values = {}
for line in (root / '.env').read_text().splitlines():
    if line.strip() and not line.lstrip().startswith('#') and '=' in line:
        key, value = line.split('=', 1)
        values[key.strip()] = value.strip().strip('\"\'')
fields = {'tmdb': 'TMDB_READ_ACCESS_TOKEN', 'dandanID': 'DANDANPLAY_APP_ID', 'dandanSecret': 'DANDANPLAY_APP_SECRET'}
payload = {name: values.get(key, '') for name, key in fields.items()}
if len(payload['tmdb']) > 8192 or any(len(v) > 2048 for k,v in payload.items() if k != 'tmdb'):
    raise SystemExit('Invalid credential lengths; no values printed.')
container = Path(subprocess.check_output(['xcrun', 'simctl', 'get_app_container', args.udid, 'com.doki.tv', 'data'], text=True).strip())
destination = container / 'Documents' / '.doki-services.json'
destination.parent.mkdir(exist_ok=True)
fd = os.open(destination, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, 'w') as handle: json.dump(payload, handle)
os.chmod(destination, 0o600)
print('Provisioned allowlisted API configuration. Next normal launch imports it into Keychain and removes the staging file.')
print('No Bangumi password, database URL, Hub signing key or encryption key was copied.')
