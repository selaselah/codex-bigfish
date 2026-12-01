#!/usr/bin/env python3
"""App-owned observer entry point; never needs a system Python installation."""
from pathlib import Path
import argparse
import fcntl
import json
import os
import plistlib
import shutil
import signal
import subprocess
import sys
import threading
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
LEGACY = 'local.desktop.bigfatbluefish.codex-observer'


def migrate_legacy(state_dir, home):
    """Retire only the existing CoFish agent, after an explicit Connect action."""
    path = home / 'Library/LaunchAgents' / (LEGACY + '.plist')
    if path.is_symlink():
        raise ValueError('Unexpected legacy service alias; no configuration was changed')
    if not path.exists():
        return {'retired': False}
    data = plistlib.loads(path.read_bytes())
    arguments = data.get('ProgramArguments', [])
    if data.get('Label') != LEGACY or not any(Path(str(a)).name == 'observe.py' for a in arguments):
        raise ValueError('The legacy service label belongs to an unrecognized program; it was not changed')
    state_dir.mkdir(parents=True, exist_ok=True)
    backup = state_dir / 'codex-legacy-agent-backup.plist'
    if backup.is_symlink():
        raise ValueError('Unexpected backup alias; no configuration was changed')
    if not backup.exists():
        shutil.copy2(path, backup)
        backup.chmod(0o600)
    # A fixture home never operates the real user's launchd job.
    if home.resolve() != Path.home().resolve():
        raise ValueError('Fixture migration must use a mocked launchctl runner')
    domain = 'gui/' + str(os.getuid()) + '/' + LEGACY
    result = subprocess.run(['/bin/launchctl', 'bootout', domain], capture_output=True, timeout=8)
    for _ in range(40):
        check = subprocess.run(['/bin/launchctl', 'print', domain], capture_output=True, timeout=3)
        if check.returncode:
            break
        time.sleep(.1)
    else:
        raise RuntimeError('The old observer did not stop; its configuration has been preserved')
    if result.returncode and result.returncode not in (3, 113):
        # launchctl sometimes returns a different not-loaded code. The print
        # gate above, rather than an arbitrary success assumption, is decisive.
        pass
    # launchd unregistering is earlier than the observer's graceful exit. Wait
    # for its own lock so the app reader never races the retiring service.
    with (state_dir / 'codex-observer.lock').open('a') as lock:
        for _ in range(50):
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                time.sleep(.1)
        else:
            raise RuntimeError('Another observer still owns the data lock; legacy configuration was preserved')
    path.unlink()
    return {'retired': True, 'backup': str(backup)}


def run(args):
    from bridge import atomic_json
    import observe
    args.state_dir.mkdir(parents=True, exist_ok=True)
    if not args.codex_home.is_dir():
        raise FileNotFoundError('The selected Codex directory does not exist')
    os.environ['COFISH_OBSERVER_RUN_ID'] = args.run_id
    os.environ['COFISH_OBSERVER_BUILD'] = '283'
    # An orphan must not continue reading chats after CoFish has exited/crashed.
    def watch_parent():
        while True:
            time.sleep(1)
            if os.getppid() != args.parent_pid:
                os.kill(os.getpid(), signal.SIGTERM)
                return
    threading.Thread(target=watch_parent, daemon=True).start()
    try:
        observe.run(args.codex_home, args.state_dir)
    except Exception as error:
        atomic_json(args.state_dir / 'codex-observer.json', {
            'pid': os.getpid(), 'updated_at': time.time(), 'status': 'error',
            'run_id': args.run_id, 'version': '283',
            'error': 'permission_denied' if isinstance(error, PermissionError) else type(error).__name__,
        })
        print('CoFish observer failed: ' + type(error).__name__, file=sys.stderr, flush=True)
        raise SystemExit(1)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('command', choices=('run', 'migrate'))
    parser.add_argument('--state-dir', type=Path, required=True)
    parser.add_argument('--codex-home', type=Path, default=Path.home() / '.codex')
    parser.add_argument('--parent-pid', type=int, default=os.getppid())
    parser.add_argument('--run-id', default='')
    parser.add_argument('--home', type=Path, default=Path.home())
    args = parser.parse_args()
    if args.command == 'run':
        run(args)
    else:
        print(json.dumps(migrate_legacy(args.state_dir, args.home)))


if __name__ == '__main__':
    main()
