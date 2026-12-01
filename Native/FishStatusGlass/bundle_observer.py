#!/usr/bin/env python3
"""Assemble a relocatable, offline Codex adapter with its own CPython runtime."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import tarfile
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[2]
SOURCES = ROOT / 'Integrations/codex'
FILES = ('service.py', 'observe.py', 'bridge.py', 'tasks.py', 'sessions.py', 'metadata.py', 'remotes.py', 'remote_probe.py', 'desktop_ipc.py')


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def runtime():
    spec = json.loads((SOURCES / 'runtime-manifest.json').read_text())
    cache = ROOT / 'work/codex-python-runtime' / spec['release']
    cache.mkdir(parents=True, exist_ok=True)
    archive = cache / 'runtime.tar.gz'
    if not archive.exists() or digest(archive) != spec['sha256']:
        temp = cache / 'download.part'
        with urlopen(Request(spec['url'], headers={'User-Agent': 'CoFish-build'}), timeout=60) as src, temp.open('wb') as dst:
            shutil.copyfileobj(src, dst)
        if digest(temp) != spec['sha256']:
            raise ValueError('CPython download SHA256 differs from the pinned official release')
        temp.replace(archive)
    target = cache / 'unpacked'
    if not (target / 'python/bin/python3').exists():
        temp = cache / 'extracting'
        if temp.exists():
            shutil.rmtree(temp)
        temp.mkdir()
        with tarfile.open(archive) as tar:
            for member in tar.getmembers():
                path = (temp / member.name).resolve()
                if not path.is_relative_to(temp.resolve()) or member.isdev():
                    raise ValueError('Unsafe runtime archive member')
                if member.issym() or member.islnk():
                    base = path.parent if member.issym() else temp
                    if not (base / member.linkname).resolve().is_relative_to(temp.resolve()):
                        raise ValueError('Runtime symlink leaves its payload')
            tar.extractall(temp)
        temp.replace(target)
    return target / 'python', spec


def assemble(destination):
    python, spec = runtime()
    file_hashes = {name: digest(SOURCES / name) for name in FILES}
    notices = SOURCES / 'RuntimeNotices'
    if not (notices / 'Sources.json').is_file():
        raise ValueError('Runtime notices/source availability records are missing')
    for path in sorted(notices.rglob('*')):
        if path.is_file():
            file_hashes['RuntimeNotices/' + str(path.relative_to(notices))] = digest(path)
    fingerprint = hashlib.sha256(json.dumps({'runtime': spec['sha256'], 'files': file_hashes}, sort_keys=True).encode()).hexdigest()
    stamp = destination / 'manifest.json'
    if stamp.exists() and json.loads(stamp.read_text()).get('fingerprint') == fingerprint:
        verify(destination)
        return
    if destination.exists():
        shutil.rmtree(destination)
    destination.mkdir(parents=True)
    shutil.copytree(python, destination / 'python', symlinks=True)
    for name in FILES:
        shutil.copy2(SOURCES / name, destination / name)
    shutil.copytree(notices, destination / 'RuntimeNotices')
    shutil.copy2(SOURCES / 'runtime-manifest.json', destination / 'runtime-source.json')
    (destination / 'README.txt').write_text(
        'CoFish local Codex observer, bundled for offline use.\n'
        'CPython runtime: python-build-standalone; source and checksum in runtime-source.json.\n'
        'Runtime licenses and third-party notices are retained inside python/ and RuntimeNotices/.\n'
        'No Python, Homebrew, Xcode, CLI hooks, or API key is required on the user machine.\n')
    stamp.write_text(json.dumps({'format': 1, 'version': '283', 'fingerprint': fingerprint,
                                 'files': file_hashes, 'python': spec}, indent=2) + '\n')
    verify(destination)


def verify(payload):
    stamp = json.loads((payload / 'manifest.json').read_text())
    for name, expected in stamp['files'].items():
        if digest(payload / name) != expected:
            raise ValueError('Bundled observer source mismatch: ' + name)
    env = {'PATH': '/usr/bin:/bin', 'HOME': os.environ['HOME'], 'LANG': 'en_US.UTF-8'}
    result = subprocess.run([str(payload / 'python/bin/python3'), '-I', '-B', '-c',
        'import sys,sqlite3,fcntl,ssl,json;print(json.dumps({"version":sys.version_info[:3],"sqlite":sqlite3.sqlite_version}))'],
        env=env, check=True, text=True, capture_output=True)
    print('Bundled offline runtime verified: ' + result.stdout.strip(), flush=True)


def main():
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--app', type=Path)
    group.add_argument('--destination', type=Path)
    args = parser.parse_args()
    if args.app:
        app = args.app.resolve()
        if app != (ROOT / 'Builds/RebuiltBigFish.app').resolve():
            raise ValueError('Only this checkout\'s selected rebuilt app may be packaged')
        info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
        if info.get('CFBundleIdentifier') != 'local.desktop.rebuiltbigfish':
            raise ValueError('Unexpected application identity')
        destination = app / 'Contents/Resources/CoFishCodex'
    else:
        destination = args.destination.resolve()
        if not destination.is_relative_to((ROOT / 'work').resolve()):
            raise ValueError('Development payloads must stay in this repository work directory')
    assemble(destination)


if __name__ == '__main__':
    main()
