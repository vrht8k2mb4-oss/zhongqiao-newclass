import json
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import site_downloads as downloads


APK = 'newclass.apk'
IPA = 'newclass-unsigned.ipa'
EXTENDED = 'newclass-extended-unsigned.ipa'


def asset(asset_id, name, count, day=1, sha='a'):
    return {'id': asset_id, 'name': name, 'download_count': count, 'state': 'uploaded',
            'created_at': f'2026-12-{day:02d}T10:00:00Z', 'digest': 'sha256:' + sha * 64,
            'size': 512}


def release(tag, *assets):
    return {'tag_name': tag, 'draft': False, 'assets': list(assets)}


class DownloadTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.output = Path(temp.name) / 'downloads.json'
        self.apk = asset(10, APK, 12)
        self.standard = asset(20, IPA, 4)
        self.extended = asset(21, EXTENDED, 8, sha='b')
        self.responses = {
            'tags/latest': release('latest', self.apk, asset(1, 'version.json', 999),
                                   asset(3, 'other.apk', 100), asset(4, IPA, 100)),
            'tags/ios-unsigned': release('ios-unsigned', self.standard, self.extended,
                                         asset(2, 'ios.json', 900), asset(5, 'SHA256SUMS', 50)),
            'assets/1': {'apk': APK, 'versionName': '1.6.0', 'versionCode': 101, 'sha256': 'A' * 64},
            'assets/2': {'versionName': '1.5.0', 'versionCode': 70, 'assets': [
                {'name': IPA, 'sha256': 'a' * 64}, {'name': EXTENDED, 'sha256': 'b' * 64}]},
        }
        self.run = self.enterContext(patch.object(subprocess, 'run', side_effect=self.api))

    def api(self, args, **kwargs):
        self.assertEqual(args[:4], ['gh', 'api', '--method', 'GET'])
        self.assertTrue(args[4].startswith(downloads.API + '/'))
        path = args[4][len(downloads.API) + 1:]
        value = self.responses[path]  # Any package-body request fails the test.
        accept = 'application/octet-stream' if path.startswith('assets/') else 'application/vnd.github+json'
        self.assertEqual(args[5:], ['-H', f'Accept: {accept}'])
        if isinstance(value, int):
            return subprocess.CompletedProcess(args, 1, b'', f'gh: Error (HTTP {value})'.encode())
        body = value if isinstance(value, bytes) else json.dumps(value).encode()
        return subprocess.CompletedProcess(args, 0, body, b'')

    def update(self, android, ios):
        ledger = downloads.publish(self.output)
        self.assertEqual(ledger, json.loads(self.output.read_text(encoding='utf-8')))
        self.assertEqual(downloads.summary(ledger), {
            'android': {'total': android[0], 'current': android[1]},
            'ios': {'total': ios[0], 'current': ios[1]},
        })
        return ledger['assets']

    def test_cli_read_only_packages_and_versions(self):
        with patch.object(sys, 'argv', ['site_downloads.py', str(self.output)]):
            runpy.run_path(downloads.__file__, run_name='__main__')
        self.assertEqual(self.run.call_count, 4)
        before = self.output.read_bytes()
        rows = self.update((12, 12), (12, 12))
        self.assertEqual(before, self.output.read_bytes())
        self.assertEqual(set(rows), {'10', '20', '21'})
        self.assertEqual(rows['10'], {'assetId': 10, 'tag': 'latest', 'name': APK, 'downloadCount': 12,
                                      'createdAt': self.apk['created_at'], 'versionName': '1.6.0',
                                      'versionCode': 101})
        for key in ('20', '21'):
            self.assertEqual(rows[key]['versionName'], '1.5.0')
            self.assertEqual(rows[key]['versionCode'], 70)

    def test_missing_draft_and_partial_uploads(self):
        with patch.dict(self.responses, {'tags/latest': 404, 'tags/ios-unsigned': 404}):
            self.assertEqual(self.update((0, 0), (0, 0)), {})
        self.update((12, 12), (12, 12))
        self.responses['tags/latest']['draft'] = True
        self.apk['download_count'] = 101
        self.extended['state'] = 'starter'
        self.standard['download_count'] = 6
        self.update((12, 12), (14, 14))
        self.responses['tags/ios-unsigned'] = 404
        self.responses['tags/latest'] = release('latest', asset(11, APK, 2, day=2))
        rows = self.update((14, 2), (14, 14))
        self.assertIsNone(rows['11']['versionCode'])

    def test_required_tag_allows_first_release_but_rejects_empty_existing_one(self):
        with patch.dict(self.responses, {'tags/latest': 404}):
            ledger = downloads.publish(self.output, required_tag='latest')
            self.assertEqual(set(ledger['assets']), {'20', '21'})
        self.update((12, 12), (12, 12))
        before = self.output.read_bytes()
        self.standard['download_count'] += 4
        for source in [release('latest'), release('latest', asset(1, 'version.json', 20)),
                       release('latest', dict(self.apk, state='starter')),
                       dict(release('latest', self.apk), draft=True)]:
            with patch.dict(self.responses, {'tags/latest': source}), self.assertRaises(ValueError):
                downloads.publish(self.output, required_tag='latest')
            self.assertEqual(before, self.output.read_bytes())
        with self.assertRaises(ValueError):
            downloads.publish(self.output, required_tag='other')

    def test_required_tag_collects_every_uploaded_variant_even_without_manifest(self):
        self.responses['tags/latest'] = release('latest', dict(self.apk, state='starter'))
        self.responses['tags/ios-unsigned'] = release('ios-unsigned', self.standard, self.extended)
        ledger = downloads.publish(self.output, required_tag='ios-unsigned')
        self.assertEqual(set(ledger['assets']), {'20', '21'})
        self.assertEqual(downloads.summary(ledger)['ios'], {'total': 12, 'current': 12})
        before = self.output.read_bytes()
        self.standard['download_count'] += 2
        self.extended['download_count'] = None
        with self.assertRaises(ValueError):
            downloads.publish(self.output, required_tag='ios-unsigned')
        self.assertEqual(before, self.output.read_bytes())

    def test_duplicates_stale_snapshots_and_independent_platform_replacement(self):
        self.responses['tags/latest']['assets'].extend([asset(10, APK, 18), asset(10, APK, 3)])
        self.update((18, 18), (12, 12))
        self.responses['tags/latest'] = release('latest', asset(9, APK, 2, day=2))
        self.update((20, 2), (12, 12))
        self.responses['tags/latest'] = release('latest', asset(10, APK, 19))
        self.responses['tags/ios-unsigned'] = release('ios-unsigned', asset(30, IPA, 1), self.standard)
        self.update((21, 2), (13, 9))
        self.responses['tags/ios-unsigned'] = release('ios-unsigned', asset(31, EXTENDED, 0, day=3))
        self.update((21, 2), (13, 1))

    def test_manifest_lags_one_ipa_then_catches_up(self):
        self.update((12, 12), (12, 12))
        self.responses['tags/ios-unsigned']['assets'][0] = asset(22, IPA, 1, day=2, sha='c')
        rows = self.update((12, 12), (13, 9))
        self.assertIsNone(rows['22']['versionName'])
        self.assertEqual(rows['21']['versionCode'], 70)
        info = self.responses['assets/2']
        info.update(versionName='1.6.1-beta', versionCode=71)
        info['assets'][0]['sha256'] = 'c' * 64
        info['assets'][1]['sha256'] = 'd' * 64
        rows = self.update((12, 12), (13, 9))
        self.assertEqual(rows['22']['versionCode'], 71)
        self.assertEqual(rows['21']['versionCode'], 70)
        self.assertEqual(rows['20']['versionName'], '1.5.0')

    def test_missing_or_unsafe_metadata_never_inferred(self):
        info = self.responses['assets/1']
        for change in [{'apk': 'wrong.apk'}, {'sha256': 'b' * 64}, {'sha256': None},
                       {'versionCode': True}, {'versionName': '../x'}]:
            with self.subTest(change=change), patch.dict(info, change):
                self.assertIsNone(self.update((12, 12), (12, 12))['10']['versionCode'])
        with patch.dict(self.apk, {'digest': None}):
            self.assertIsNone(self.update((12, 12), (12, 12))['10']['versionCode'])
        self.update((12, 12), (12, 12))
        self.apk['download_count'] = 17
        for invalid in [404, b'{', {'versionCode': 1}, dict(info, sha256='b' * 64)]:
            with patch.dict(self.responses, {'assets/1': invalid}):
                self.assertEqual(self.update((17, 17), (12, 12))['10']['versionCode'], 101)
        with patch.dict(self.responses['tags/latest']['assets'][1], {'size': 2_000_001}):
            self.run.reset_mock()
            self.update((17, 17), (12, 12))
            self.assertEqual(self.run.call_count, 3)

    def test_failure_or_corrupt_history_never_overwrites(self):
        self.update((12, 12), (12, 12))
        before = self.output.read_bytes()
        self.apk['download_count'] = 33
        with patch.dict(self.responses, {'tags/ios-unsigned': 503}), self.assertRaises(RuntimeError):
            downloads.publish(self.output)
        self.assertEqual(before, self.output.read_bytes())
        for change in [{'id': True}, {'id': 20}, {'download_count': -1}, {'download_count': True},
                       {'created_at': '2026-12-01'}]:
            with self.subTest(change=change), patch.dict(self.apk, change), self.assertRaises(ValueError):
                downloads.publish(self.output)
            self.assertEqual(before, self.output.read_bytes())
        for bad in [b'{', b'{"schema":2,"assets":{}}', before.replace(b'"assetId": 10', b'"assetId": 42')]:
            self.output.write_bytes(bad)
            with self.assertRaises(ValueError):
                downloads.publish(self.output)
            self.assertEqual(bad, self.output.read_bytes())


if __name__ == '__main__':
    unittest.main()
