import copy
import json
import os
from pathlib import Path
import plistlib
import socket
import struct
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

from desktop_ipc import DesktopRemoteReader, compatible_desktop, conversation_row, safe_socket
from remotes import RemoteMonitor

HOST = 'remote-control:env_fixture'
CHAT = '00000000-0000-4000-8000-000000000001'
CLIENT = '00000000-0000-4000-8000-000000000002'
OWNER = '00000000-0000-4000-8000-000000000003'


class CompatibilityTests(unittest.TestCase):
    def test_desktop_identity_is_independent_of_release_and_build_number(self):
        with tempfile.TemporaryDirectory() as directory:
            contents = Path(directory) / 'ChatGPT.app/Contents'
            (contents / 'MacOS').mkdir(parents=True)
            executable = contents / 'MacOS/ChatGPT'
            with patch('desktop_ipc.subprocess.check_output', return_value=str(executable) + '\n'):
                for version, build, identifier, expected in (
                        ('26.1111.21308', '27194', 'com.openai.codex', True),
                        ('26.1111.71704', '29030', 'com.openai.codex', True),
                        ('26.1111.71704', 'unknown-build', 'com.openai.codex', True),
                        ('99.0', '99999', 'com.openai.codex', True),
                        ('26.1111.71704', '29030', 'unrelated.app', False)):
                    with self.subTest(version=version, build=build, identifier=identifier):
                        (contents / 'Info.plist').write_bytes(plistlib.dumps(dict(
                            CFBundleIdentifier=identifier, CFBundleShortVersionString=version,
                            CFBundleVersion=build)))
                        self.assertEqual(compatible_desktop(), expected)


def state(unread=False):
    return dict(id=CHAT, hostId=HOST, title='远程聊天', threadSource='user', cwd='/work/project',
        createdAt=900000, updatedAt=1000000, threadRuntimeStatus=dict(type='idle'), hasUnreadTurn=unread,
        turnHistory=dict(kind='canonical', history=dict(entitiesByKey={'turn:t1': dict(turnId='t1', status='completed',
            turnStartedAtMs=990000, durationMs=10000, params=dict(input='PRIVATE PROMPT'),
            items=[dict(type='reasoning', text='PRIVATE REASONING'), dict(type='commandExecution', output='PRIVATE OUTPUT'),
                dict(type='agentMessage', phase='analysis', text='PRIVATE ANALYSIS'),
                dict(type='agentMessage', phase='final_answer', text='公开回复', completedAtMs=1000000)])})))


def packet(method, params, source=OWNER, version=1):
    return dict(type='broadcast', method=method, version=version, sourceClientId=source, params=params)


class ProjectionTests(unittest.TestCase):
    def test_canonical_history_public_preview_and_exact_completed_turn(self):
        row = conversation_row(state(), HOST, CHAT, 1000)
        self.assertEqual(row['chat']['message'], '公开回复')
        self.assertEqual(row['chat']['project_name'], '未分组项目')
        self.assertEqual(row['chat']['project_id'], 'unassigned')
        self.assertEqual(row['chat']['display_state'], 'complete_read')
        self.assertEqual(row['read'], dict(source_chat_id=CHAT, turn_id='t1'))
        self.assertNotIn('PRIVATE', json.dumps(row))
        self.assertEqual(conversation_row(state(True), HOST, CHAT, 1000)['chat']['display_state'], 'complete_unread')
        self.assertIsNone(conversation_row(state(True), HOST, CHAT, 1000)['read'])

    def test_new_active_turn_overrides_old_read_completion_and_waits_for_input(self):
        raw = state()
        raw['threadRuntimeStatus'] = dict(type='active', activeFlags=['waitingOnUserInput'])
        raw['turnHistory']['history']['entitiesByKey']['turn:t2'] = dict(turnId='t2', status='inProgress', turnStartedAtMs=1001000,
            items=[dict(type='agentMessage', text='请选择', phase='commentary')])
        row = conversation_row(raw, HOST, CHAT, 1002)
        self.assertEqual(row['task']['state'], 'waiting')
        self.assertEqual(row['task']['turn_id'], 't2')
        self.assertEqual(row['chat']['display_state'], 'idle')
        self.assertIsNone(row['read'])

    def test_unknown_read_state_cannot_acknowledge_a_completion(self):
        raw = state()
        del raw['hasUnreadTurn']
        self.assertIsNone(conversation_row(raw, HOST, CHAT, 1000)['read'])
        self.assertEqual(conversation_row(raw, HOST, CHAT, 1000)['chat']['display_state'], 'idle')
        with self.assertRaises(ValueError):
            conversation_row(raw, 'another-host', CHAT, 1000)
        raw['source'] = dict(subAgent=dict(parent_thread_id='parent'))
        self.assertIsNone(conversation_row(raw, HOST, CHAT, 1000))

    def test_unknown_activity_layout_keeps_metadata_without_guessing_reads(self):
        raw = state()
        raw['turnHistory'] = dict(kind='future-layout', private='PRIVATE FUTURE HISTORY')
        value = conversation_row(raw, HOST, CHAT, 1000)
        self.assertEqual(value['chat']['title'], '远程聊天')
        self.assertIsNone(value['task'])
        self.assertIsNone(value['read'])
        self.assertIn('turn_history_format', value['issues'])
        self.assertNotIn('PRIVATE', repr(value))
        raw = state()
        raw['threadRuntimeStatus'] = dict(type='future-status')
        self.assertIsNone(conversation_row(raw, HOST, CHAT, 1000)['read'])

    def test_unknown_message_visibility_never_becomes_a_public_preview(self):
        raw = state()
        raw['turnHistory']['history']['entitiesByKey']['turn:t1']['items'].append(
            dict(type='agentMessage', phase='future-private-phase', text='PRIVATE NEW PHASE'))
        value = conversation_row(raw, HOST, CHAT, 1000)
        self.assertEqual(value['chat']['message'], '公开回复')
        self.assertNotIn('PRIVATE', repr(value))


class WireTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        (self.home / 'ipc').mkdir(mode=0o700)
        self.path = self.home / 'ipc/ipc.sock'

    def test_unsafe_endpoint_is_not_contacted(self):
        self.path.touch()
        with self.assertRaises(OSError):
            safe_socket(self.path)
        self.path.unlink()
        server = socket.socket(socket.AF_UNIX)
        self.addCleanup(server.close)
        server.bind(str(self.path))
        self.path.chmod(0o666)
        with self.assertRaises(OSError):
            safe_socket(self.path)

    def test_transport_refuses_turns_history_reads_and_read_acknowledgements(self):
        reader = DesktopRemoteReader(self.home)
        for method in ('thread-follower-start-turn', 'thread-follower-steer-turn', 'thread-follower-load-complete-history', 'thread/readState/update'):
            with self.assertRaises(ValueError):
                reader.send(dict(type='request', method=method))
        with self.assertRaises(ValueError):
            reader.send(dict(type='broadcast', method='thread-read-state-changed', params={}))
        with self.assertRaises(ValueError):
            reader.send(dict(type='client-discovery-response',response=dict(canHandle=True)))

    def test_stale_snapshots_never_extend_work_or_acknowledge_read(self):
        reader=DesktopRemoteReader(self.home)
        reader.thread=threading.Thread()  # Keep this pure snapshot test off real sockets.
        reader.status='connected'
        reader.records[(HOST,CHAT)]=dict(at=1000,row=conversation_row(state(),HOST,CHAT,1000))
        result=reader.read([dict(host_id=HOST)],1040)[HOST]
        self.assertEqual(result['status'],'disconnected')
        self.assertEqual(len(result['chats']),1)
        self.assertEqual(result['tasks'],[])
        self.assertEqual(result['read_completions'],[])

    def test_real_framing_discovery_targeting_patch_resync_and_disconnect(self):
        (self.home/'codex-desktop-remote-chats.json').write_text(json.dumps(dict(version=1,chats=[[HOST,CHAT]])))
        server = socket.socket(socket.AF_UNIX)
        server.bind(str(self.path))
        self.path.chmod(0o600)
        server.listen(1)
        server.settimeout(5)
        failures, captured = [], []
        stop = threading.Event()
        self.addCleanup(stop.set)
        def read(stream):
            def exact(n):
                value = b''
                while len(value) < n:
                    part = stream.recv(n-len(value))
                    if not part:
                        raise EOFError()
                    value += part
                return value
            return json.loads(exact(struct.unpack('<I', exact(4))[0]))
        def write(stream, value):
            data = json.dumps(value).encode()
            raw = struct.pack('<I', len(data)) + data
            for start in range(0, len(raw), 13):
                stream.sendall(raw[start:start+13])
        def serve():
            try:
                stream, _ = server.accept()
                with stream:
                    stream.settimeout(5)
                    p = read(stream);captured.append(p)
                    self.assertEqual(p['method'], 'initialize')
                    write(stream, dict(type='response', requestId=p['requestId'], resultType='success', method='initialize', result=dict(clientId=CLIENT)))
                    # Local chats and other accounts do not enter this directory.
                    for host in ('local', 'remote-control:env_other'):
                        write(stream, packet('thread-stream-following-changed', dict(hostId=host, conversationId=CHAT, following=True)))
                    p = read(stream);captured.append(p)
                    self.assertEqual(p['params']['hostId'], HOST)
                    self.assertEqual(p['method'], 'thread-owner-discovery')
                    write(stream, dict(type='response', requestId=p['requestId'], resultType='success', method=p['method'], handledByClientId=OWNER, result=dict(supportsUntrustedAppInput=True)))
                    for i in range(2):
                        p = read(stream);captured.append(p)
                        self.assertEqual(p['targetClientIds'], [OWNER])
                        self.assertEqual(p['method'], 'thread-stream-following-changed')
                        value = state();value['title'] = '更新后' if i else '远程聊天'
                        params = dict(hostId=HOST, conversationId=CHAT, change=dict(type='snapshot', revision=i+1, conversationState=value))
                        spoof = copy.deepcopy(params);spoof['change']['conversationState']['title'] = 'FORGED'
                        write(stream, packet('thread-stream-state-changed', spoof, source=CLIENT, version=13))
                        write(stream, packet('thread-stream-state-changed', params, version=13))
                        if i == 0:
                            write(stream, packet('thread-stream-state-changed', dict(hostId=HOST, conversationId=CHAT,
                                change=dict(type='patches', baseRevision=999, revision=1000, patches=[dict(op='replace',path=['title'],value='untrusted patch')])), version=13))
                    stop.wait(5)
            except Exception as error:
                failures.append(error)
            finally:
                server.close()
        worker = threading.Thread(target=serve, daemon=True)
        worker.start()
        reader = DesktopRemoteReader(self.home, compatible=lambda: True, directory=self.home)
        self.addCleanup(reader.close)
        hosts = [dict(host_id=HOST)]
        deadline = time.monotonic()+5
        while time.monotonic() < deadline:
            result = reader.read(hosts)[HOST]
            if result['chats'] and result['chats'][0]['title'] == '更新后':
                break
            time.sleep(.03)
        self.assertEqual(result['status'], 'connected')
        self.assertEqual(result['chats'][0]['title'], '更新后')
        self.assertEqual(len(captured), 4)
        self.assertNotIn('PRIVATE', repr(reader.records))
        stop.set();reader.close();worker.join(timeout=2)
        self.assertFalse(reader.thread.is_alive())
        self.assertEqual(failures, [])

    def test_desktop_identity_failure_sends_no_protocol_bytes(self):
        server = socket.socket(socket.AF_UNIX)
        self.addCleanup(server.close)
        server.bind(str(self.path));self.path.chmod(0o600);server.listen(1)
        checked = threading.Event()
        def reject():
            checked.set()
            return False
        reader = DesktopRemoteReader(self.home, compatible=reject)
        self.addCleanup(reader.close)
        hosts = [dict(host_id=HOST)]
        deadline = time.monotonic()+1
        while time.monotonic()<deadline:
            result=reader.read(hosts)[HOST]
            if checked.is_set():break
            time.sleep(.01)
        self.assertTrue(checked.is_set())
        self.assertEqual(result['status'], 'disconnected')
        self.assertFalse(select_ready(server))

    def test_future_snapshot_version_and_extra_fields_keep_working(self):
        reader = DesktopRemoteReader(self.home)
        reader.client = CLIENT
        reader.wanted = {HOST}
        reader.owners = {(HOST, CHAT): OWNER}
        reader.next_snapshot = {}
        reader.status = 'connected'
        reader.thread = threading.Thread()
        raw = state()
        raw['futureField'] = dict(content='PRIVATE UNKNOWN FIELD')
        reader.handle(packet('thread-stream-state-changed', dict(hostId=HOST, conversationId=CHAT,
            change=dict(type='snapshot', conversationState=raw)), version=999))
        result = reader.read([dict(host_id=HOST)])[HOST]
        self.assertEqual(result['status'], 'connected')
        self.assertEqual(result['chats'][0]['title'], '远程聊天')
        self.assertEqual(result['read_completions'], [dict(source_chat_id=CHAT, turn_id='t1')])
        self.assertNotIn('PRIVATE', repr(reader.records))

    def test_one_incompatible_chat_does_not_disconnect_other_chats(self):
        reader = DesktopRemoteReader(self.home)
        other = '00000000-0000-4000-8000-000000000004'
        reader.client = CLIENT
        reader.wanted = {HOST}
        reader.owners = {(HOST, CHAT): OWNER, (HOST, other): OWNER}
        reader.next_snapshot = {}
        reader.status = 'connected'
        reader.thread = threading.Thread()
        valid = state();valid['id'] = other
        broken = state();del broken['threadSource']
        for chat, raw in ((CHAT, broken), (other, valid)):
            reader.handle(packet('thread-stream-state-changed', dict(hostId=HOST, conversationId=chat,
                change=dict(type='snapshot', conversationState=raw)), version=14))
        result = reader.read([dict(host_id=HOST)])[HOST]
        self.assertEqual(result['status'], 'connected')
        self.assertEqual([r['source_chat_id'] for r in result['chats']], [other])
        self.assertEqual([r['source_chat_id'] for r in result['read_completions']], [other])
        self.assertEqual(result['issues'], ['missing_thread_source'])


def select_ready(server):
    import select
    return bool(select.select([server], [], [], 0)[0])


class MonitorTests(unittest.TestCase):
    def test_remote_lifecycle_read_receipt_and_disconnect_are_scoped(self):
        from tasks import TaskCatalog
        from metadata import task_identity
        from bridge import update
        with tempfile.TemporaryDirectory() as directory:
            home=Path(directory)/'Codex';home.mkdir()
            output=Path(directory)/'State';output.mkdir()
            (home/'.codex-global-state.json').write_text(json.dumps({'selected-remote-host-id':HOST}))
            class Reader:
                closed=False
                result={}
                def read(self,hosts,now):return {HOST:self.result}
                def close(self):self.closed=True
            reader=Reader();monitor=RemoteMonitor(home,output,desktop_reader=reader)
            def tick(raw,now):
                row=conversation_row(raw,HOST,CHAT,now)
                reader.result=dict(now=now,status='connected',tasks=[row['task']]if row['task']else[],chats=[row['chat']],read_completions=[row['read']]if row['read']else[])
                monitor.tick(now)
                return TaskCatalog(home,output).publish(now)
            try:
                # Initial historical completions do not celebrate or make bowls.
                tick(state(True),1000)
                self.assertFalse((output/'state.json').exists())
                raw=state();raw['threadRuntimeStatus']=dict(type='active',activeFlags=[])
                turn=raw['turnHistory']['history']['entitiesByKey'].pop('turn:t1')
                turn.update(turnId='t2',status='inProgress',turnStartedAtMs=1001000)
                raw['turnHistory']['history']['entitiesByKey']['turn:t2']=turn
                tasks=tick(raw,1001)
                self.assertEqual(tasks[0]['session_id'],task_identity(HOST,CHAT))
                self.assertEqual(tasks[0]['state'],'working')
                raw.update(hasUnreadTurn=True,threadRuntimeStatus=dict(type='idle'))
                turn.update(status='completed',durationMs=1000)
                tasks=tick(raw,1002)
                self.assertEqual(tasks[0]['state'],'complete')
                command=json.loads((output/'state.json').read_text())['command_id']
                tick(raw,1003)
                self.assertEqual(json.loads((output/'state.json').read_text())['command_id'],command)
                raw['hasUnreadTurn']=False
                tick(raw,1004)
                self.assertEqual(json.loads((output/'codex-remote-tasks.json').read_text())['read_completions'],[dict(session_id=task_identity(HOST,CHAT),turn_id='t2')])
                update(dict(hook_event_name='UserPromptSubmit',session_id=CHAT,turn_id='local'),output,now=1005)
                reader.result=dict(status='disconnected',now=1005)
                monitor.tick(1005)
                self.assertEqual([t['session_id']for t in TaskCatalog(home,output).publish(1005)if t['state']=='working'],[CHAT])
            finally:monitor.close(now=1006)
            self.assertTrue(reader.closed)


if __name__ == '__main__':
    unittest.main()
