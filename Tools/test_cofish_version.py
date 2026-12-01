import importlib.util
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('cofish_version', Path(__file__).with_name('cofish_version.py'))
version = importlib.util.module_from_spec(spec)
spec.loader.exec_module(version)


class VersionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / 'Tools').mkdir()
        shutil.copy2(Path(version.__file__), self.root / 'Tools/cofish_version.py')
        (self.root / 'version.json').write_text('{"version":"0.1.0","build":1}\n')
        (self.root / 'ProjectSettings').mkdir()
        self.settings = self.root / 'ProjectSettings/ProjectSettings.asset'
        self.settings.write_text('  bundleVersion: 0.1.0\n  buildNumber:\n    Standalone: 1\n    iPhone: 7\n  retained: yes\n')

    def cli(self, *args):
        return subprocess.run([sys.executable, str(self.root / 'Tools/cofish_version.py'), *args],
                              capture_output=True, text=True)

    def test_patch_and_build_workflow_preserves_unrelated_settings(self):
        self.assertEqual(self.cli('show').stdout.strip(), '0.1.0 (1)')
        self.assertEqual(self.cli('bump', 'patch').stdout.strip(), '0.1.1 (2)')
        self.assertEqual(self.cli('bump', 'build').stdout.strip(), '0.1.1 (3)')
        self.assertEqual(self.cli('check').returncode, 0)
        self.assertIn('iPhone: 7\n  retained: yes', self.settings.read_text())

    def test_minor_and_major_reset_lower_components_keep_build_monotonic(self):
        self.assertEqual(version.bump('minor', self.root), dict(version='0.2.0', build=2))
        self.assertEqual(version.bump('major', self.root), dict(version='1.0.0', build=3))

    def test_invalid_versions_rejected_before_settings_mutation(self):
        before = self.settings.read_bytes()
        for text, build in [('01.1.0', 1), ('0.1', 1), ('0.1.0-beta', 1), ('0.1.0', True), ('0.1.0', 0)]:
            (self.root / 'version.json').write_text(json.dumps(dict(version=text, build=build)))
            self.assertNotEqual(self.cli('bump', 'build').returncode, 0)
            self.assertEqual(self.settings.read_bytes(), before)

    def test_drift_and_missing_settings_do_not_partially_bump(self):
        before = (self.root / 'version.json').read_bytes()
        self.settings.write_text(self.settings.read_text().replace('Standalone: 1', 'Standalone: 9'))
        self.assertNotEqual(self.cli('check').returncode, 0)
        self.assertNotEqual(self.cli('bump', 'patch').returncode, 0)
        self.assertEqual((self.root / 'version.json').read_bytes(), before)
        self.settings.write_text('unsupported settings format')
        self.assertNotEqual(self.cli('bump', 'patch').returncode, 0)
        self.assertEqual((self.root / 'version.json').read_bytes(), before)

    def test_app_mismatch_or_wrong_identity_cannot_be_published(self):
        app = self.root / 'Builds/RebuiltBigFish.app'
        contents = app / 'Contents'; resources = contents / 'Resources'
        resources.mkdir(parents=True)
        (resources / 'CoFish-Version.json').write_text(json.dumps(version.load(self.root)))
        info = dict(CFBundleIdentifier='local.desktop.rebuiltbigfish', CFBundleShortVersionString='0.1.0', CFBundleVersion='1')
        path = contents / 'Info.plist'; path.write_bytes(plistlib.dumps(info))
        self.assertEqual(version.check(self.root, app), dict(version='0.1.0', build=1))
        info['CFBundleVersion'] = '0'; path.write_bytes(plistlib.dumps(info))
        result = self.cli('package')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('rebuild', result.stderr)
        self.assertFalse((self.root / 'outputs').exists())
        info['CFBundleVersion'] = '1'; info['CFBundleIdentifier'] = 'reference.app'; path.write_bytes(plistlib.dumps(info))
        with self.assertRaises(ValueError):version.validate_app(app, version.load(self.root))

    def test_existing_release_is_never_overwritten(self):
        # The full application/signature/ZIP path is exercised on the actual
        # built app. Check collision ordering without needing a fake signature.
        from unittest.mock import patch
        destination = self.root / 'outputs/releases/0.1.0-build.1'; destination.mkdir(parents=True)
        marker = destination / 'original'; marker.write_text('keep')
        with patch.object(version, 'check', return_value=version.load(self.root)), patch.object(version.subprocess, 'run'):
            with self.assertRaisesRegex(ValueError, 'already exists'):version.package(self.root)
        self.assertEqual(marker.read_text(), 'keep')


if __name__ == '__main__':
    unittest.main()
