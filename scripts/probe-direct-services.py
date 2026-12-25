#!/usr/bin/env python3
"""Read local credentials, query only official APIs, print sanitized status only."""
import json, hashlib, base64, time, urllib.request, urllib.error
from pathlib import Path
root = Path(__file__).resolve().parents[1]
values = {}
for line in (root / '.env').read_text().splitlines():
    if line.strip() and not line.lstrip().startswith('#') and '=' in line:
        key, value = line.split('=', 1)
        values[key.strip()] = value.strip().strip('\"\'')
def probe(name, url, headers):
    try:
        req = urllib.request.Request(url, headers=headers)
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, *args): return None
        with urllib.request.build_opener(NoRedirect).open(req, timeout=20) as r:
            body = r.read(2 * 1024 * 1024)
            data = json.loads(body)
            print(json.dumps({'service': name, 'http': r.status, 'businessSuccess': data.get('success', True), 'resultCount': len(data.get('animes', [])) if name == 'dandanplay' else None}))
    except urllib.error.HTTPError as e:
        print(json.dumps({'service': name, 'http': e.code}))
    except Exception:
        print(json.dumps({'service': name, 'error': 'network_or_response_failure'}))
if values.get('TMDB_READ_ACCESS_TOKEN'):
    probe('tmdb', 'https://api.themoviedb.org/3/configuration', {'Authorization': 'Bearer ' + values['TMDB_READ_ACCESS_TOKEN']})
if values.get('DANDANPLAY_APP_ID') and values.get('DANDANPLAY_APP_SECRET'):
    path = '/api/v2/search/episodes'
    stamp = str(int(time.time()))
    signature = base64.b64encode(hashlib.sha256((values['DANDANPLAY_APP_ID'] + stamp + path + values['DANDANPLAY_APP_SECRET']).encode()).digest()).decode()
    probe('dandanplay', 'https://api.dandanplay.net' + path + '?anime=%E8%BD%BB%E9%9F%B3%E5%B0%91%E5%A5%B3&episode=1', {'X-AppId': values['DANDANPLAY_APP_ID'], 'X-Timestamp': stamp, 'X-Signature': signature})
