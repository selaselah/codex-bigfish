"""Read-only follower of Codex Desktop's already loaded remote conversations.

This is a versioned desktop compatibility adapter, not a remote account client.
It never launches Codex, installs a plugin, claims ownership, resumes a chat,
loads history, sends user input, or changes read receipts. The shared IPC router
is transport only; no VS Code task/plugin integration is used.
"""
import copy
import ctypes
import json
import math
import os
from pathlib import Path
import plistlib
import select
import socket
import stat
import struct
import subprocess
import threading
import time
import uuid

from tasks import SESSION, clean, text_content
from bridge import atomic_json

MAX_FRAME = 32 * 1024 * 1024
MAX_CHATS = 4096
SNAPSHOT_INTERVAL = 15
STALE_AFTER = 35


def compatible_desktop():
    """Verify desktop identity, not its marketing version or build number.

    Protocol compatibility is checked on the actual initialization and owner
    snapshots. A patch release with unchanged data needs no allowlist update.
    """
    try:
        commands = subprocess.check_output(['/bin/ps', '-A', '-o', 'comm='], text=True, timeout=2)
        for command in commands.splitlines():
            exe = Path(command.strip())
            if exe.name not in ('ChatGPT', 'Codex') or exe.parent.name != 'MacOS':
                continue
            if exe.parent.parent.name != 'Contents':
                continue
            info = plistlib.loads((exe.parent.parent / 'Info.plist').read_bytes())
            if info.get('CFBundleIdentifier') == 'com.openai.codex':
                return True
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return False


def safe_socket(path):
    """No symlinks, other users, writable directories, or new router startup."""
    item, parent = path.lstat(), path.parent.lstat()
    if (not stat.S_ISSOCK(item.st_mode) or item.st_uid != os.getuid()
            or stat.S_IMODE(item.st_mode) != 0o600 or not stat.S_ISDIR(parent.st_mode)
            or parent.st_uid != os.getuid() or parent.st_mode & 0o022):
        raise OSError('unsafe_desktop_socket')


def same_user_peer(stream):
    uid, gid = ctypes.c_uint(), ctypes.c_uint()
    libc = ctypes.CDLL(None, use_errno=True)
    return libc.getpeereid(stream.fileno(), ctypes.byref(uid), ctypes.byref(gid)) == 0 and uid.value == os.getuid()


def number(value, fallback=0):
    return value if type(value) in (int, float) and math.isfinite(value) else fallback


def milliseconds(value):
    return number(value) / 1000


def conversation_row(state, host, chat, now):
    """Project a transient snapshot to public metadata; retain no tool/reasoning data."""
    if not isinstance(state, dict) or state.get('id') != chat or state.get('hostId') != host:
        raise ValueError('mismatched_conversation')
    if not isinstance(state.get('threadSource'), str):
        raise ValueError('missing_thread_source')
    source = state.get('source')
    if (state.get('threadSource') != 'user' or state.get('parentThreadId')
            or isinstance(source, dict) and any(k.lower().replace('_', '') == 'subagent' for k in source)):
        return None
    issues = []
    turns = state.get('turns', [])
    history = state.get('turnHistory')
    if history is not None:
        canonical = history.get('history') if isinstance(history, dict) and history.get('kind') == 'canonical' else None
        entities = canonical.get('entitiesByKey') if isinstance(canonical, dict) else None
        if isinstance(entities, dict):
            turns = [entry for entry in entities.values() if isinstance(entry, dict) and entry.get('turnId')]
        else:
            # Keep the independently valid title/project row, but never guess
            # lifecycle or read receipts from an unknown history representation.
            issues.append('turn_history_format')
            turns = []
    if not isinstance(turns, list):
        issues.append('turns_format')
        turns = []
    turns = sorted((t for t in turns if isinstance(t, dict)), key=lambda t: (t.get('status') == 'inProgress', number(t.get('turnStartedAtMs'))))
    latest = turns[-1] if turns else {}
    turn_id = clean(latest.get('turnId'), 256)
    message, message_at = '', 0
    for turn in reversed(turns):
        items = turn.get('items', [])
        for item in reversed(items if isinstance(items, list) else []):
            if (not isinstance(item, dict) or item.get('type') not in ('agentMessage', 'AgentMessage')
                    or item.get('phase') not in (None, 'commentary', 'final_answer', 'final')
                    or item.get('channel') not in (None, 'commentary', 'final')):
                continue
            message = text_content(item.get('text') or item.get('content'))
            if message:
                message_at = milliseconds(item.get('completedAtMs') or item.get('startedAtMs'))
                break
        if message:
            break
    # This desktop stream exposes cwd but no authoritative project membership.
    # A directory is not a Codex project; keep it unassigned rather than invent
    # a project from the last path component (including projectless worktrees).
    row = dict(source_chat_id=chat, title=clean(state.get('title'), 160) or '未命名聊天',
               project_id='unassigned', project_name='未分组项目', message=message,
               message_at=str(message_at) if message_at else '', created_at=milliseconds(state.get('createdAt')),
               display_state='idle', display_turn_id='')
    runtime = state.get('threadRuntimeStatus')
    runtime = runtime if isinstance(runtime, dict) else {}
    runtime_known = runtime.get('type') in ('idle', 'active')
    if not runtime_known:
        issues.append('runtime_status_format')
    active = runtime.get('type') == 'active' or latest.get('status') == 'inProgress'
    flags = runtime.get('activeFlags', [])
    flags = flags if isinstance(flags, list) else []
    waiting = active and (bool(state.get('requests')) or any(f in ('waitingOnUserInput', 'waitingOnApproval') for f in flags if isinstance(f, str)))
    completed = bool(turn_id) and latest.get('status') == 'completed' and not active and runtime_known
    unread = state.get('hasUnreadTurn')
    if completed and isinstance(unread, bool):
        row.update(display_state='complete_unread' if unread else 'complete_read', display_turn_id=turn_id)
    task = None
    if turn_id and (active and latest.get('status') == 'inProgress' or completed):
        at = milliseconds(state.get('updatedAt')) or now
        if completed:
            started = milliseconds(latest.get('turnStartedAtMs'))
            if started:
                at = started + max(0, milliseconds(latest.get('durationMs')))
        task = dict(row, turn_id=turn_id, state='waiting' if waiting else 'working' if active else 'complete',
                    source_at=min(now, at), summary=message or ('等待回复' if waiting else '正在思考'), activity='message' if message else '')
    return dict(chat=row, task=task, read=dict(source_chat_id=chat, turn_id=turn_id) if completed and unread is False else None,
                issues=issues)


class DesktopRemoteReader:
    """One bounded, reconnectable IPC follower, stopped with the CoFish observer."""
    def __init__(self, home, compatible=None, directory=None):
        self.path = Path(home) / 'ipc/ipc.sock'
        self.compatible = compatible or compatible_desktop
        self.lock = threading.Lock()
        self.stop = threading.Event()
        self.wake = threading.Event()
        self.thread = None
        self.stream = None
        self.wanted = set()
        self.records = {}
        self.issues = {}
        self.connection_issue = None
        self.status = 'disconnected'
        self.cache = Path(directory) / 'codex-desktop-remote-chats.json' if directory else None
        self.seeds = set()
        if self.cache:
            try:
                if self.cache.stat().st_size <= 1024*1024:
                    cached = json.loads(self.cache.read_text())
                    for entry in cached.get('chats', [])[:MAX_CHATS]:
                        if (isinstance(entry, list) and len(entry) == 2 and isinstance(entry[0], str)
                                and entry[0].startswith('remote-control:env_') and len(entry[0]) <= 256
                                and isinstance(entry[1], str) and SESSION.fullmatch(entry[1])):
                            self.seeds.add(tuple(entry))
            except (OSError, ValueError, AttributeError, TypeError):
                pass

    def read(self, hosts, now=None):
        now = time.time() if now is None else now
        wanted = {h['host_id'] for h in hosts}
        with self.lock:
            changed = wanted != self.wanted
            self.wanted = wanted
            self.records = {k: v for k, v in self.records.items() if k[0] in wanted}
            self.issues = {k: v for k, v in self.issues.items() if k[0] in wanted}
            if wanted and self.thread is None and not self.stop.is_set():
                self.thread = threading.Thread(target=self.run, name='cofish-desktop-remote', daemon=True)
                self.thread.start()
            result = {}
            for host in wanted:
                records = [r for (h, _), r in self.records.items() if h == host]
                fresh = [r for r in records if now - r['at'] <= STALE_AFTER and self.status == 'connected']
                status = self.status
                if status == 'connected':
                    status = 'connected' if fresh else 'disconnected' if records else 'unsupported' if any(h == host for h, _ in self.issues) else 'loaded_only'
                result[host] = dict(now=now, status=status,
                    chats=[copy.deepcopy(r['row']['chat']) for r in records],
                    tasks=[copy.deepcopy(r['row']['task']) for r in fresh if r['row']['task']],
                    read_completions=[dict(r['row']['read']) for r in fresh if r['row']['read']],
                    issues=sorted({reason for (h, _), reasons in self.issues.items() if h == host for reason in reasons}
                                  | ({self.connection_issue} if self.connection_issue else set())))
        if changed:
            self.wake.set()
        return result

    def close(self):
        self.stop.set()
        self.wake.set()
        with self.lock:
            self.status = 'disconnected'
        stream = self.stream
        if stream:
            try:
                stream.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        if self.thread:
            self.thread.join(timeout=3)

    def remember(self, key):
        # Only confirmed owner snapshots become startup discovery hints. This
        # cache contains identities, never messages, credentials or read flags.
        if key not in self.seeds:
            self.seeds.add(key)
            if self.cache:
                atomic_json(self.cache, dict(version=1, chats=sorted(self.seeds)), ensure_ascii=False)

    def send(self, packet):
        # A hard allowlist keeps this reader from growing a mutation fallback.
        kind, method = packet.get('type'), packet.get('method')
        if kind == 'request' and method not in ('initialize', 'thread-owner-discovery'):
            raise ValueError('read_only_transport')
        if kind == 'broadcast' and (method != 'thread-stream-following-changed' or packet.get('params', {}).get('following') is not True):
            raise ValueError('read_only_transport')
        if kind not in ('request', 'broadcast', 'response', 'client-discovery-response'):
            raise ValueError('unknown_packet')
        if kind == 'client-discovery-response' and packet.get('response', {}).get('canHandle') is not False:
            raise ValueError('read_only_transport')
        if kind == 'response' and packet.get('resultType') != 'error':
            raise ValueError('read_only_transport')
        data = json.dumps(packet, separators=(',', ':')).encode()
        self.stream.sendall(struct.pack('<I', len(data)) + data)

    def request(self, method, params, key=None):
        ident = str(uuid.uuid4())
        self.pending[ident] = (method, key, time.monotonic() + 5)
        self.send(dict(type='request', requestId=ident, sourceClientId=self.client,
                       method=method, version=0 if method == 'initialize' else 1, params=params, timeoutMs=4000))

    def discover(self, key):
        now = time.monotonic()
        if now < self.retry.get(key, 0) or any(p[1] == key for p in self.pending.values()):
            return
        if len(self.retry) >= MAX_CHATS and key not in self.retry:
            raise ValueError('directory_limit')
        self.retry[key] = now + 10
        self.request('thread-owner-discovery', dict(hostId=key[0], conversationId=key[1]), key)

    def follow(self, key):
        self.send(dict(type='broadcast', method='thread-stream-following-changed', version=1,
                       sourceClientId=self.client, targetClientIds=[self.owners[key]],
                       params=dict(hostId=key[0], conversationId=key[1], following=True)))
        self.next_snapshot[key] = time.monotonic() + SNAPSHOT_INTERVAL

    def handle(self, packet):
        kind = packet.get('type')
        if kind == 'client-discovery-request':
            self.send(dict(type='client-discovery-response', requestId=packet['requestId'], response=dict(canHandle=False)))
            return
        if kind == 'request':
            self.send(dict(type='response', requestId=packet['requestId'], resultType='error', error='cofish-readonly-no-handler'))
            return
        if kind == 'response':
            pending = self.pending.pop(packet.get('requestId'), None)
            if not pending:
                return
            method, key, _ = pending
            if packet.get('resultType') != 'success' or packet.get('method') != method:
                if method == 'initialize':
                    raise ValueError('incompatible_initialize')
                return
            result = packet.get('result', {})
            if method == 'initialize':
                try:
                    self.client = str(uuid.UUID(result['clientId']))
                except (KeyError, ValueError, TypeError, AttributeError):
                    raise ValueError('incompatible_initialize') from None
                with self.lock:
                    self.status = 'connected'
                    self.connection_issue = None
            elif result.get('supportsUntrustedAppInput') is True:
                owner = str(uuid.UUID(packet['handledByClientId']))
                if owner != self.client:
                    self.owners[key] = owner
                    self.follow(key)
            return
        if kind != 'broadcast' or self.client == 'initializing-client':
            return
        params = packet.get('params', {})
        if not isinstance(params, dict):
            return
        key = params.get('hostId'), params.get('conversationId')
        with self.lock:
            wanted = key[0] in self.wanted
        if not wanted or not isinstance(key[1], str) or not SESSION.fullmatch(key[1]):
            return
        method, version = packet.get('method'), packet.get('version')
        if method == 'thread-stream-following-changed' and params.get('following') is True:
            if key not in self.owners:
                self.discover(key)
        elif method == 'thread-read-state-changed' and key in self.owners:
            self.next_snapshot[key] = min(self.next_snapshot[key], time.monotonic() + 1)
        elif method == 'thread-stream-state-changed' and packet.get('sourceClientId') == self.owners.get(key):
            change = params.get('change', {})
            if not isinstance(change, dict) or type(version) is not int or version < 0:
                with self.lock:
                    self.records.pop(key, None)
                    self.issues[key] = ['snapshot_envelope_format']
                self.next_snapshot[key] = time.monotonic() + SNAPSHOT_INTERVAL
                return
            if change.get('type') == 'snapshot':
                now = time.time()
                try:
                    row = conversation_row(change.get('conversationState'), *key, now)
                except ValueError as error:
                    with self.lock:
                        self.records.pop(key, None)
                        self.issues[key] = [str(error)]
                    self.next_snapshot[key] = time.monotonic() + SNAPSHOT_INTERVAL
                    return
                with self.lock:
                    if row:
                        previous = self.records.get(key, {}).get('row', {}).get('chat', {})
                        if row['issues'] and not row['chat']['message']:
                            for field in ('message', 'message_at'):
                                row['chat'][field] = previous.get(field, row['chat'].get(field, ''))
                        self.records[key] = dict(at=now, row=row)
                        if row['issues']:
                            self.issues[key] = row['issues']
                        else:
                            self.issues.pop(key, None)
                    else:
                        self.records.pop(key, None)
                        self.issues.pop(key, None)
                if row:
                    self.remember(key)
                self.next_snapshot[key] = time.monotonic() + SNAPSHOT_INTERVAL
            elif change.get('type') == 'patches':
                # Do not keep a whole private conversation tree to apply patches.
                # Coalesce patches and ask its existing owner for an authoritative
                # snapshot; no history load/resume/read acknowledgement is sent.
                self.next_snapshot[key] = min(self.next_snapshot[key], time.monotonic() + 2)

    def connection(self):
        self.client = 'initializing-client'
        self.pending, self.owners, self.retry, self.next_snapshot = {}, {}, {}, {}
        self.request('initialize', dict(clientType='cofish'))
        buffer = b''
        while not self.stop.is_set():
            with self.lock:
                wanted = set(self.wanted)
            if not wanted:
                return
            for key in list(self.owners):
                if key[0] not in wanted:
                    self.owners.pop(key)
                    self.next_snapshot.pop(key, None)
            now = time.monotonic()
            if self.client != 'initializing-client':
                for key in self.seeds:
                    if key[0] in wanted and key not in self.owners:
                        self.discover(key)
            for ident, (method, key, deadline) in list(self.pending.items()):
                if now > deadline:
                    self.pending.pop(ident, None)
                    if method == 'initialize':
                        raise TimeoutError('initialize_timeout')
            for key, due in list(self.retry.items()):
                if key[0] in wanted and key not in self.owners and now >= due:
                    self.discover(key)
            for key, due in list(self.next_snapshot.items()):
                if now >= due:
                    self.follow(key)
            if not select.select([self.stream], [], [], .25)[0]:
                continue
            chunk = self.stream.recv(65536)
            if not chunk:
                raise EOFError()
            buffer += chunk
            chunk = b''
            while len(buffer) >= 4:
                size = struct.unpack_from('<I', buffer)[0]
                if not 0 < size <= MAX_FRAME:
                    raise ValueError('frame_limit')
                if len(buffer) < size + 4:
                    break
                packet = json.loads(buffer[4:4 + size])
                buffer = buffer[4 + size:]
                if not isinstance(packet, dict):
                    raise ValueError('invalid_packet')
                self.handle(packet)
                del packet  # Do not retain the last full conversation while idle.

    def run(self):
        while not self.stop.is_set():
            try:
                with self.lock:
                    wanted = bool(self.wanted)
                if not wanted:
                    self.wake.wait(.5)
                    self.wake.clear()
                    continue
                safe_socket(self.path)
                if not self.compatible():
                    with self.lock:
                        self.status = 'disconnected'
                else:
                    stream = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    self.stream = stream
                    stream.settimeout(1)
                    stream.connect(str(self.path))
                    if not same_user_peer(stream):
                        raise OSError('different_user_peer')
                    self.connection()
            except ValueError as error:
                with self.lock:
                    self.status = 'unsupported' if str(error).startswith('incompatible_') else 'error'
                    self.connection_issue = str(error) if str(error) in ('incompatible_initialize', 'frame_limit', 'invalid_packet') else 'invalid_protocol_frame'
            except (OSError, KeyError, TypeError, EOFError):
                with self.lock:
                    self.status = 'disconnected'
            finally:
                if self.stream:
                    self.stream.close()
                    self.stream = None
            self.wake.wait(3)
            self.wake.clear()
