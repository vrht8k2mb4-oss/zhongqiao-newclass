"""Accumulate public rolling-release download counters before packages are replaced."""

import argparse
import json
import re
import subprocess
import tempfile
from datetime import datetime
from pathlib import Path


API = 'repos/adnogpu/newclass/releases'
RELEASES = {
    'latest': ('android', 'version.json', ('newclass.apk',)),
    'ios-unsigned': ('ios', 'ios.json', ('newclass-unsigned.ipa', 'newclass-extended-unsigned.ipa')),
}
VERSION = re.compile(r'[0-9]+(?:\.[0-9]+){1,3}(?:[-+][a-zA-Z0-9.+-]+)?')
MAX_BYTES = 2_000_000


def require(condition, message):
    if not condition:
        raise ValueError(message)


def positive(value):
    return type(value) is int and 0 < value < 2**53


def valid_version(name, code):
    return isinstance(name, str) and len(name) <= 64 and VERSION.fullmatch(name) and positive(code)


def github(path, *, binary=False):
    accept = 'application/octet-stream' if binary else 'application/vnd.github+json'
    result = subprocess.run(['gh', 'api', '--method', 'GET', f'{API}/{path}', '-H', f'Accept: {accept}'],
                            capture_output=True, timeout=45)
    if result.returncode:
        if b'(HTTP 404)' in result.stderr:
            return None
        raise RuntimeError(f'GitHub API request failed for {path}')
    require(len(result.stdout) <= MAX_BYTES, 'Oversized GitHub response')
    payload = json.loads(result.stdout)
    require(isinstance(payload, dict), 'Expected a GitHub JSON object')
    return payload


def manifest(uploaded, filename):
    candidates = [a for a in uploaded if a['name'] == filename]
    if len(candidates) != 1:
        return None
    item = candidates[0]
    if not positive(item.get('id')) or not positive(item.get('size')) or item['size'] > MAX_BYTES:
        return None
    try:
        return github(f"assets/{item['id']}", binary=True)
    except (ValueError, RecursionError):
        # An invalid optional manifest cannot identify a version, but counts are independent.
        return None


def version(data, asset):
    if not data or not valid_version(data.get('versionName'), data.get('versionCode')):
        return None, None
    name = asset['name']
    if name == 'newclass.apk':
        sha = data.get('sha256') if data.get('apk') == name else None
    else:
        packages = data.get('assets')
        if not isinstance(packages, list):
            return None, None
        matches = [p for p in packages if isinstance(p, dict) and p.get('name') == name]
        sha = matches[0].get('sha256') if len(matches) == 1 else None
    if (isinstance(sha, str) and re.fullmatch('[0-9a-fA-F]{64}', sha)
            and asset.get('digest') == f'sha256:{sha.lower()}'):
        return data['versionName'], data['versionCode']
    return None, None


def collect(required_tag):
    require(required_tag is None or required_tag in RELEASES, 'Unknown required tag')
    for tag, (_, filename, names) in RELEASES.items():
        source = github(f'tags/{tag}')
        if source is None:  # First publication has no counters to archive.
            continue
        if source.get('draft') is True:
            require(tag != required_tag, f'Unpublished release for {tag}')
            continue
        require(source['tag_name'] == tag and source['draft'] is False, 'Unexpected release')
        require(isinstance(source['assets'], list), 'Invalid release assets')
        uploaded = [a for a in source['assets'] if a['state'] == 'uploaded']
        packages = [a for a in uploaded if a['name'] in names]
        if not packages:
            require(tag != required_tag, f'No uploaded packages for {tag}')
            continue
        data = manifest(uploaded, filename)
        for asset in packages:
            name, code = version(data, asset)
            yield {'assetId': asset.get('id'), 'tag': tag, 'name': asset['name'],
                   'createdAt': asset.get('created_at'), 'downloadCount': asset.get('download_count'),
                   'versionName': name, 'versionCode': code}


def validate(key, item):
    require(positive(item['assetId']) and key == str(item['assetId']), 'Invalid asset ID')
    require(item['tag'] in RELEASES and item['name'] in RELEASES[item['tag']][2], 'Invalid package')
    count = item['downloadCount']
    require(type(count) is int and 0 <= count < 2**53, 'Invalid download count')
    name, code = item['versionName'], item['versionCode']
    require((name is None and code is None) or valid_version(name, code), 'Invalid package version')
    require(isinstance(item['createdAt'], str), 'Invalid asset creation time')
    created = datetime.fromisoformat(item['createdAt'].replace('Z', '+00:00'))
    require(created.tzinfo is not None, 'Missing asset creation time zone')
    return created, item['assetId']


def summary(ledger):
    """Count each ID once and use the newest known upload of each filename for current."""
    require(type(ledger['schema']) is int and ledger['schema'] == 1, 'Unknown downloads schema')
    require(isinstance(ledger['assets'], dict), 'Invalid download ledger')
    result = {platform: {'total': 0, 'current': 0} for platform, _, _ in RELEASES.values()}
    latest = {}
    for key, item in ledger['assets'].items():
        order = validate(key, item)
        platform = RELEASES[item['tag']][0]
        result[platform]['total'] += item['downloadCount']
        slot = platform, item['name']
        if slot not in latest or order > latest[slot][0]:
            latest[slot] = order, item['downloadCount']
    for (platform, _), (_, count) in latest.items():
        result[platform]['current'] += count
    return result


def publish(output, *, required_tag=None):
    """Merge both releases. Before replacement, require packages on an existing target release."""
    output = Path(output)
    observations = list(collect(required_tag))
    ledger = {'schema': 1, 'assets': {}}
    if output.exists():
        ledger = json.loads(output.read_text(encoding='utf-8'))
        summary(ledger)  # Never reset or silently repair a damaged history.
    for item in observations:
        key = str(item['assetId'])
        validate(key, item)
        previous = ledger['assets'].get(key)
        if previous:
            require(all(previous[k] == item[k] for k in ('tag', 'name', 'createdAt')),
                    'Conflicting asset identity')
            item['downloadCount'] = max(previous['downloadCount'], item['downloadCount'])
            if previous['versionName'] is not None:
                item['versionName'] = previous['versionName']
                item['versionCode'] = previous['versionCode']
        ledger['assets'][key] = item

    encoded = json.dumps(ledger, ensure_ascii=False, sort_keys=True, indent=2) + '\n'
    temp = tempfile.NamedTemporaryFile(dir=output.parent, delete=False)
    path = Path(temp.name)
    try:
        with temp:
            temp.write(encoded.encode('utf-8'))
        path.replace(output)
    finally:
        path.unlink(missing_ok=True)
    return ledger


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, metavar='FILE')
    parser.add_argument('--required-tag', choices=RELEASES,
                        help='Fail if this existing release has no uploaded packages')
    args = parser.parse_args()
    publish(args.output, required_tag=args.required_tag)
