"""Archive before clobbering a rolling release, or refresh both public site files."""

import argparse
import subprocess
import sys
import tempfile
import time
from pathlib import Path

# Only import the checked-out tools, never Python code from the data branch.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import site_data
import site_downloads


REMOTE = 'https://github.com/adnogpu/newclass.git'
BRANCH = 'website-data'
GIT = ['git', '-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential']


def sync(directory, archive_only=None, require_ios=False):
    subprocess.run([*GIT, 'clone', '--quiet', '--depth=1', '--single-branch', '--branch', BRANCH,
                    '--no-tags', REMOTE, str(directory)], check=True, timeout=60)
    history = directory / 'downloads.json'
    snapshot = directory / 'site.json'
    if not history.is_file() or history.is_symlink() or snapshot.is_symlink():
        raise ValueError('Expected an existing download ledger and regular site files')
    ledger = site_downloads.publish(history, required_tag=archive_only)
    print('GitHub package downloads:', site_downloads.summary(ledger), flush=True)
    files = [history.name]
    if not archive_only:
        site_data.publish(snapshot, require_ios=require_ios, ledger=ledger)
        files.append(snapshot.name)

    def git(*args):
        return subprocess.run([*GIT, *args], cwd=directory, timeout=60, check=True)

    git('add', '--', *files)
    if not subprocess.check_output([*GIT, 'diff', '--cached', '--name-only'], cwd=directory):
        return
    git('-c', 'user.name=github-actions[bot]',
        '-c', 'user.email=41898282+github-actions[bot]@users.noreply.github.com',
        'commit', '-m', 'Archive package downloads' if archive_only else 'Sync website releases and downloads')
    # A conflicting writer must win over a stale snapshot. Never force-push.
    git('push', 'origin', f'HEAD:refs/heads/{BRANCH}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive-only', choices=site_downloads.RELEASES)
    parser.add_argument('--require-ios', action='store_true')
    args = parser.parse_args()
    for attempt in range(4):
        try:
            with tempfile.TemporaryDirectory() as directory:
                sync(Path(directory), args.archive_only, args.require_ios)
            return
        except (subprocess.SubprocessError, RuntimeError, KeyError, ValueError) as error:
            if attempt == 3:
                raise
            # Re-read both releases AND the last accepted counts on every retry.
            print(f'Website data changed or release unavailable, retrying: {error}', flush=True)
            time.sleep(10 * (attempt + 1))


if __name__ == '__main__':
    main()
