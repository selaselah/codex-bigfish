"""App-owned integration tests; all homes/state live under a disposable root."""
import json
import fcntl
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

import service


class MigrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.state = self.home / 'state'
        self.plist = self.home / 'Library/LaunchAgents' / (service.LEGACY + '.plist')
        self.plist.parent.mkdir(parents=True)

    def write(self, program='observe.py'):
        self.plist.write_bytes(plistlib.dumps({'Label': service.LEGACY,
            'ProgramArguments': ['/old/python3', '/old/' + program]}))

    def test_no_agent_needs_no_system_change(self):
        with patch.object(service.subprocess, 'run') as run:
            self.assertEqual(service.migrate_legacy(self.state, self.home), {'retired': False})
            run.assert_not_called()

    def test_unknown_label_program_preserved(self):
        self.write('other.py')
        before = self.plist.read_bytes()
        with self.assertRaises(ValueError), patch.object(service.subprocess, 'run') as run:
            service.migrate_legacy(self.state, self.home)
        self.assertEqual(before, self.plist.read_bytes())
        run.assert_not_called()

    def test_explicit_migration_backups_exact_config(self):
        self.write();before = self.plist.read_bytes()
        with patch.object(service.Path, 'home', return_value=self.home), patch.object(service.subprocess, 'run',
            side_effect=[subprocess.CompletedProcess([], 0), subprocess.CompletedProcess([], 3)]) as run:
            result = service.migrate_legacy(self.state, self.home)
        self.assertTrue(result['retired']);self.assertFalse(self.plist.exists())
        self.assertEqual(before, Path(result['backup']).read_bytes())
        self.assertEqual(run.call_args_list[0].args[0], ['/bin/launchctl', 'bootout', 'gui/' + str(os.getuid()) + '/' + service.LEGACY])

    def test_failed_stop_keeps_original(self):
        self.write();before = self.plist.read_bytes()
        with patch.object(service.Path, 'home', return_value=self.home), patch.object(service.subprocess, 'run',
             return_value=subprocess.CompletedProcess([], 0)), patch.object(service.time, 'sleep'), self.assertRaises(RuntimeError):
            service.migrate_legacy(self.state, self.home)
        self.assertEqual(before, self.plist.read_bytes())

    def test_symlink_config_is_not_followed(self):
        target = self.home / 'other.plist';target.write_text('untouched')
        self.plist.symlink_to(target)
        with self.assertRaises(ValueError):service.migrate_legacy(self.state, self.home)
        self.assertEqual(target.read_text(), 'untouched')

    def test_unregister_does_not_race_a_still_running_reader(self):
        self.write();before=self.plist.read_bytes();self.state.mkdir()
        with (self.state / 'codex-observer.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with patch.object(service.Path, 'home', return_value=self.home), patch.object(service.subprocess, 'run',
                side_effect=[subprocess.CompletedProcess([], 0), subprocess.CompletedProcess([], 3)]), patch.object(service.time, 'sleep'), self.assertRaises(RuntimeError):
                service.migrate_legacy(self.state, self.home)
        self.assertEqual(self.plist.read_bytes(),before)


@unittest.skipUnless(os.environ.get('COFISH_TEST_RUNTIME'), 'requires the bundled standalone runtime')
class OfflineRuntimeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cofish integration ')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.home = self.root / 'Codex data';(self.home / 'sessions').mkdir(parents=True)
        self.state = self.root / 'State data'
        self.runtime = Path(os.environ['COFISH_TEST_RUNTIME'])
        self.payload = self.runtime.parents[2]

    def launch(self, parent=None):
        env = {'HOME': str(self.root), 'PATH': '/usr/bin:/bin', 'LANG': 'en_US.UTF-8',
               'PYTHONPATH': '/does/not/exist', 'PYTHONHOME': '/does/not/exist'}
        p = subprocess.Popen([str(self.runtime), '-I', '-B', str(self.payload / 'service.py'), 'run',
            '--codex-home', str(self.home), '--state-dir', str(self.state), '--run-id', 'fixture-run',
            '--parent-pid', str(os.getpid() if parent is None else parent)], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(lambda: self.stop(p))
        return p

    def stop(self, p):
        if p.poll() is None:p.terminate()
        p.communicate(timeout=6)

    def heartbeat(self, p):
        for _ in range(60):
            path = self.state / 'codex-observer.json'
            if path.exists():
                data = json.loads(path.read_text())
                if data.get('pid') == p.pid and data.get('status') == 'running':return data
            if p.poll() is not None:self.fail('Bundled observer failed: ' + p.stderr.read().decode())
            time.sleep(.05)
        self.fail('No fresh running heartbeat')

    def test_no_external_python_or_shell_profile(self):
        p=self.launch();data=self.heartbeat(p)
        self.assertEqual(data['version'], '283');self.assertEqual(data['run_id'], 'fixture-run')
        self.assertEqual(data['watched_sessions'], 0)
        self.assertTrue((self.state / 'codex-tasks.json').exists())
        self.stop(p);self.assertEqual(p.returncode, 0)

    def test_parent_exit_stops_observer(self):
        p=self.launch(parent=1);self.heartbeat(p)
        p.communicate(timeout=6);self.assertEqual(p.returncode, 0)

    def test_duplicate_process_cannot_take_over_lock(self):
        first=self.launch();self.heartbeat(first)
        second=self.launch();_,error=second.communicate(timeout=6)
        self.assertNotEqual(second.returncode, 0);self.assertIn(b'already running', error)
        self.assertIsNone(first.poll())
        self.assertEqual(json.loads((self.state / 'codex-observer.json').read_text())['pid'], first.pid)


if __name__ == '__main__':unittest.main()
