#!/usr/bin/env python3
"""CoFish's single application version, build validation and local release ZIP."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = re.compile(r'(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\Z')


def load(root=ROOT):
    data = json.loads((root / 'version.json').read_text())
    if (not isinstance(data, dict) or set(data) != {'version', 'build'}
            or not isinstance(data['version'], str) or not VERSION.fullmatch(data['version'])
            or type(data['build']) is not int or not 1 <= data['build'] <= 9999):
        raise ValueError('version.json requires version X.Y.Z (0..9999 each) and integer build 1..9999')
    return data


def unity_settings(text):
    version = re.search(r'^  bundleVersion: (\S+)\s*$', text, re.M)
    build = re.search(r'^  buildNumber:\n    Standalone: ([0-9]+)\s*$', text, re.M)
    if not version or not build:
        raise ValueError('Unity application version/build settings not found')
    return version.group(1), int(build.group(1))


def bump(level, root=ROOT):
    data = load(root)
    if level not in ('major', 'minor', 'patch', 'build'):
        raise ValueError('Unknown version increment')
    parts = [int(p) for p in data['version'].split('.')]
    if level != 'build':
        index = ('major', 'minor', 'patch').index(level)
        parts[index] += 1
        for i in range(index + 1, 3):
            parts[i] = 0
    next_version = '.'.join(map(str, parts))
    if not VERSION.fullmatch(next_version) or data['build'] >= 9999:
        raise ValueError('Version/build exceeds the supported macOS range')
    settings = root / 'ProjectSettings/ProjectSettings.asset'
    original = settings.read_text()
    current = unity_settings(original)
    if current != (data['version'], data['build']):
        raise ValueError('Unity settings differ from version.json; resolve the mismatch before bumping')
    updated = re.sub(r'(?m)^(  bundleVersion: )\S+', lambda m: m[1] + next_version, original, count=1)
    updated = re.sub(r'(?m)^(  buildNumber:\n    Standalone: )[0-9]+',
                     lambda m: m[1] + str(data['build'] + 1), updated, count=1)
    next_data = dict(version=next_version, build=data['build'] + 1)
    config = root / 'version.json'
    before = config.read_bytes()
    try:
        settings.write_text(updated)
        config.write_text(json.dumps(next_data, indent=2) + '\n')
    except OSError:
        settings.write_text(original)
        config.write_bytes(before)
        raise
    return next_data


def validate_app(app, data):
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if (info.get('CFBundleIdentifier') != 'local.desktop.rebuiltbigfish'
            or info.get('CFBundleShortVersionString') != data['version']
            or info.get('CFBundleVersion') != str(data['build'])):
        raise ValueError('Built app version/build differs from version.json; rebuild the Unity player')
    return info


def check(root=ROOT, app=None):
    data = load(root)
    actual = unity_settings((root / 'ProjectSettings/ProjectSettings.asset').read_text())
    if actual != (data['version'], data['build']):
        raise ValueError('Unity settings differ from version.json')
    if app:
        validate_app(app, data)
        if json.loads((app / 'Contents/Resources/CoFish-Version.json').read_text()) != data:
            raise ValueError('Packaged version manifest differs from version.json')
    return data


def package(root=ROOT):
    app = root / 'Builds/RebuiltBigFish.app'
    data = check(root, app)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    output = root / 'outputs/releases' / (data['version'] + '-build.' + str(data['build']))
    if output.exists():
        raise ValueError('This release already exists; bump build rather than overwriting it')
    work = root / 'work'
    work.mkdir(exist_ok=True)
    # Publish the complete directory only after the ZIP passes verification.
    with tempfile.TemporaryDirectory(prefix='cofish-release-', dir=work) as temp:
        staging = Path(temp)
        branded = staging / 'CoFish.app'
        shutil.copytree(app, branded, symlinks=True)
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(branded)], check=True)
        release = staging / 'release'
        release.mkdir()
        archive = release / ('CoFish-' + data['version'] + '-build.' + str(data['build']) + '-AppleSilicon.zip')
        subprocess.run(['/usr/bin/ditto', '-c', '-k', '--sequesterRsrc', '--keepParent',
                        str(branded), str(archive)], check=True)
        with zipfile.ZipFile(archive) as zipped:
            if zipped.testzip() is not None:
                raise ValueError('Release ZIP failed its CRC check')
        manifest = dict(data, file=archive.name, sha256=hashlib.sha256(archive.read_bytes()).hexdigest(),
                        platform='macOS-AppleSilicon', created_utc=datetime.now(timezone.utc).isoformat())
        (release / 'release.json').write_text(json.dumps(manifest, indent=2) + '\n')
        output.parent.mkdir(parents=True, exist_ok=True)
        release.rename(output)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('show')
    increment = commands.add_parser('bump')
    increment.add_argument('level', choices=('major', 'minor', 'patch', 'build'))
    verify = commands.add_parser('check')
    verify.add_argument('--app', type=Path)
    commands.add_parser('package')
    args = parser.parse_args()
    try:
        if args.command == 'package':
            print(package())
            return
        data = bump(args.level) if args.command == 'bump' else check(app=args.app) if args.command == 'check' else load()
        print(data['version'] + ' (' + str(data['build']) + ')')
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, str(error) + '\n')


if __name__ == '__main__':
    main()
