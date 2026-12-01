import json
import hashlib
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

from bridge import update
from metadata import task_identity
from remotes import RemoteMonitor, bootstrap, profiles, saved_control_hosts
from tasks import TaskCatalog

CHAT='00000000-0000-4000-8000-000000000001'
HOST='ssh:fixture'


class RemoteTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name);self.home=self.root/'Codex';self.home.mkdir()
        self.state=self.root/'State';self.state.mkdir()
        self.config=self.home/'.codex-global-state.json'
        self.config.write_text(json.dumps({'codex-managed-remote-connections':[
            dict(hostId=HOST,displayName='开发机',alias='fixture-host',hostname=None)]}))

    def monitor(self,results):
        def runner(profile,completed):
            result=results.pop(0)
            if isinstance(result,Exception):raise result
            return result
        monitor=RemoteMonitor(self.home,self.state,runner)
        self.addCleanup(monitor.close)
        return monitor

    def result(self,state='working',at=99,now=100,reads=None,turn='turn1'):
        return dict(now=now,tasks=[dict(source_chat_id=CHAT,turn_id=turn,state=state,source_at=at,
            title='Remote title',project_id='remote-project',project_name='CoFish',message='Public reply',summary='正在处理',activity='command')],read_completions=reads or [])

    def finish(self,monitor,start):
        monitor.tick(start)
        deadline=time.monotonic()+3
        while any(s.get('future')and not s['future'].done()for s in monitor.sources.values())and time.monotonic()<deadline:time.sleep(.005)
        monitor.tick(start+1)

    def test_only_saved_codex_hosts_and_safe_ssh_arguments(self):
        state=json.loads(self.config.read_text())
        state['codex-managed-remote-connections'] += [dict(hostId='bad',alias='-oProxyCommand=evil'),dict(hostId='second',sshHost='user@example',sshPort=22,identity='/existing/key')]
        self.config.write_text(json.dumps(state));found=profiles(self.home,self.state)
        self.assertEqual([p['host_id']for p in found],[HOST,'second'])
        self.assertEqual(found[0]['destination'],'fixture-host');self.assertEqual(found[1]['port'],22)
        class Process:
            returncode=0
            def communicate(self,request,timeout):return b'COFISH_REMOTE_V1 '+json.dumps(dict(now=100,tasks=[],read_completions=[],nonce=json.loads(request)['nonce'])).encode(),b''
        monitor=RemoteMonitor(self.home,self.state);self.addCleanup(monitor.close)
        with patch('remotes.subprocess.Popen',return_value=Process())as launch:
            monitor.query(found[0],[])
            args=launch.call_args.args[0]
            self.assertIn('StrictHostKeyChecking=yes',args);self.assertIn('BatchMode=yes',args)
            self.assertIn('UpdateHostKeys=no',args);self.assertIn('ControlPersist=no',args);self.assertIn('ControlPath=none',args)
            self.assertIn('fixture-host',args);self.assertIn('python3 -I -B -c',args[-1]);self.assertNotIn('shell',launch.call_args.kwargs)
            self.assertTrue(launch.call_args.kwargs['start_new_session'])

    def scoped_state(self,**preferences):
        owner=dict(userId='fixture-user',accountId='fixture-account')
        scope=hashlib.sha256(json.dumps([owner['userId'],owner['accountId']],separators=(',',':')).encode()).hexdigest()
        return {'environment-catalog-cache-v2':owner,**{'electron-account-remote-preference:'+key+':'+scope:value for key,value in preferences.items()}}

    def test_account_scoped_ssh_profiles_replace_old_unscoped_connections(self):
        state=self.scoped_state(**{'codex-managed-remote-connections':[dict(hostId=HOST,displayName='开发机',sshAlias='fixture-host')]})
        state['codex-managed-remote-connections']=[dict(hostId='obsolete',alias='old-host')]
        self.config.write_text(json.dumps(state));self.assertEqual([p['host_id']for p in profiles(self.home,self.state)],[HOST])
        key=next(k for k in state if k.startswith('electron-account-remote-preference:'));state[key]=[]
        self.config.write_text(json.dumps(state));self.assertEqual(profiles(self.home,self.state),[],'An empty scoped list must not revive the old account-global profiles')

    def test_remote_control_tabs_are_discovered_without_ssh_or_fabricated_sessions(self):
        host='remote-control:env_fixture_remote'
        state=self.scoped_state(**{'selected-remote-host-id':host,'remote-connection-auto-connect-by-host-id':{host:True}})
        self.config.write_text(json.dumps(state))
        self.assertEqual(profiles(self.home,self.state),[])
        def forbidden(*args):raise AssertionError('A Remote Control ID is not an SSH destination')
        monitor=RemoteMonitor(self.home,self.state,runner=forbidden);self.addCleanup(monitor.close)
        with patch('remotes.subprocess.Popen',side_effect=AssertionError('No network process')):
            monitor.tick(1000)
        remote=json.loads((self.state/'codex-remote-tasks.json').read_text())
        self.assertEqual(remote['hosts'],[dict(host_id=host,host_name='远程环境 remote',status='disconnected')])
        self.assertEqual(remote['chats'],[]);self.assertEqual(remote['metadata'],{});self.assertFalse(monitor.sources)
        self.assertEqual(TaskCatalog(self.home,self.state).publish(1000),[])
        self.assertEqual([h['host_id']for h in json.loads((self.state/'codex-tasks.json').read_text())['hosts']],['local',host])
        self.assertEqual([h['host_id']for h in json.loads((self.state/'codex-chat-catalog.json').read_text())['hosts']],['local',host])
        self.assertFalse((self.state/'state.json').exists(),'Discovery must not generate task animations')
        self.config.write_text(json.dumps(self.scoped_state(**{'selected-remote-host-id':'local'})))
        monitor.tick(1001);self.assertEqual(json.loads((self.state/'codex-remote-tasks.json').read_text())['hosts'],[])

    def test_remote_control_names_dedup_and_account_boundary(self):
        host='remote-control:env_fixture_A';other='remote-control:env_other_account'
        state=self.scoped_state(**{'codex-managed-remote-connections':[dict(hostId=host,envId='env_fixture_A',displayName='构建机',source='remote-control',alias='not-an-ssh-connection')],
            'selected-remote-host-id':host,'added-remote-control-env-ids':['env_fixture_A','env_fixture_B'],
            'remote-connection-auto-connect-by-host-id':{host:True,'remote-control:env_fixture_B':False}})
        state['electron-account-remote-preference:selected-remote-host-id:other-account']=other
        state['electron-account-remote-preference:remote-connection-auto-connect-by-host-id:other-account']={other:True}
        self.config.write_text(json.dumps(state));found=saved_control_hosts(self.home)
        self.assertEqual([h['host_id']for h in found],[host,'remote-control:env_fixture_B'])
        self.assertEqual(found[0]['host_name'],'构建机');self.assertEqual(profiles(self.home,self.state),[])
        self.assertNotIn(other,str(found))

    def test_remote_control_discovery_is_bounded_and_rejects_unrelated_ids(self):
        state=self.scoped_state(**{'selected-remote-host-id':'remote-control:env_selected',
            'added-remote-control-env-ids':['local','ssh:unconfigured','remote-control:env_bad%2Fpath',None]+['env_fixture_'+str(i)for i in range(20)]})
        state['environment-catalog-cache-v2']['data']=[dict(id='asenvcfg_cloud',name='Cloud configuration')]
        self.config.write_text(json.dumps(state));found=saved_control_hosts(self.home)
        self.assertEqual(len(found),8);self.assertEqual(found[0]['host_id'],'remote-control:env_selected')
        self.assertNotIn('Cloud configuration',str(found));self.assertNotIn('bad',str(found))
        self.config.write_text('[]');self.assertEqual(saved_control_hosts(self.home),[])

    def test_same_chat_on_local_and_remote_stays_separate_and_close_is_scoped(self):
        update(dict(hook_event_name='UserPromptSubmit',session_id=CHAT,turn_id='local'),self.state,now=1000)
        monitor=self.monitor([self.result()]);self.finish(monitor,1000)
        snapshot=TaskCatalog(self.home,self.state).publish(1001)
        self.assertEqual(len(snapshot),2)
        remote=next(t for t in snapshot if t['host_id']==HOST)
        self.assertEqual(remote['session_id'],task_identity(HOST,CHAT));self.assertEqual(remote['source_chat_id'],CHAT)
        self.assertEqual(remote['project_name'],'CoFish');self.assertEqual(remote['message'],'Public reply')
        stamp=next(t for t in snapshot if t['host_id']==HOST)['updated_at']
        self.assertEqual(stamp,1000,'Remote clock is translated without pretending every poll is new progress')
        monitor.close(now=1002);snapshot=TaskCatalog(self.home,self.state).publish(1002)
        self.assertEqual([t['session_id']for t in snapshot],[CHAT])

    def test_no_historical_celebration_new_completion_once_and_read_id_namespace(self):
        monitor=self.monitor([self.result('complete'),self.result('complete',108,110,turn='turn2'),self.result('complete',108,115,
            reads=[dict(source_chat_id=CHAT,turn_id='turn2')],turn='turn2')])
        self.finish(monitor,1000)
        self.assertFalse((self.state/'state.json').exists(),'Initial old completion never creates a celebration')
        self.finish(monitor,1006)
        state=json.loads((self.state/'state.json').read_text());self.assertEqual(state['action'],'cheer')
        command=state['command_id']
        self.finish(monitor,1012)
        self.assertEqual(json.loads((self.state/'state.json').read_text())['command_id'],command)
        published=json.loads((self.state/'codex-remote-tasks.json').read_text())
        self.assertEqual(published['read_completions'],[dict(session_id=task_identity(HOST,CHAT),turn_id='turn2')])

    def test_unavailable_remote_keeps_local_monitor_alive_and_reports_error(self):
        monitor=self.monitor([RuntimeError('fixture-unreachable')]);self.finish(monitor,1000)
        snapshot=json.loads((self.state/'codex-remote-tasks.json').read_text())
        self.assertEqual(snapshot['hosts'][0]['status'],'error');self.assertEqual(snapshot['read_completions'],[])
        self.assertEqual(TaskCatalog(self.home,self.state).publish(1001),[])

    def test_initial_completed_turn_never_replays_on_a_duplicate_with_new_timestamp(self):
        monitor=self.monitor([self.result('complete'),self.result('complete',108,110)])
        self.finish(monitor,1000);self.finish(monitor,1006)
        self.assertFalse((self.state/'state.json').exists(),'A duplicate historical turn is not a new completion')

    def test_pausing_source_clears_only_its_active_tasks(self):
        update(dict(hook_event_name='UserPromptSubmit',session_id=CHAT,turn_id='local'),self.state,now=1000)
        monitor=self.monitor([self.result()]);self.finish(monitor,1000)
        (self.state/'codex-remotes.json').write_text(json.dumps({HOST:dict(enabled=False)}))
        monitor.tick(1002)
        published=json.loads((self.state/'codex-remote-tasks.json').read_text())
        self.assertEqual(published['hosts'][0]['status'],'disconnected')
        self.assertEqual([t['session_id']for t in TaskCatalog(self.home,self.state).publish(1002)],[CHAT])

    def test_remote_receipt_never_uses_local_database_row(self):
        logical=task_identity(HOST,CHAT)
        with sqlite3.connect(self.home/'state_5.sqlite')as db:
            db.execute('CREATE TABLE thread_read_receipts (thread_id TEXT,first_unread_turn TEXT,last_published_turn TEXT)')
            db.execute('INSERT INTO thread_read_receipts VALUES (?,NULL,?)',(logical,'turn1'))
        (self.state/'codex-completed-tasks.json').write_text(json.dumps(dict(completed=[dict(chat_id=logical,source_chat_id=CHAT,host_id=HOST,state='complete',retained=True,turn_id='turn1')])))
        self.assertEqual(TaskCatalog(self.home,self.state).read_completions({logical:dict(state='complete',host_id=HOST,turn_id='turn1')}),[])

    def test_in_memory_probe_runs_readonly_with_no_remote_installation(self):
        folder=self.home/'sessions';folder.mkdir();rollout=folder/('rollout-'+CHAT+'.jsonl')
        rollout.write_text(json.dumps(dict(timestamp='2099-01-01T00:00:00Z',type='event_msg',payload=dict(type='task_started',turn_id='turn1')))+'\n')
        with sqlite3.connect(self.home/'state_5.sqlite')as db:
            db.execute('CREATE TABLE threads (id TEXT,title TEXT,rollout_path TEXT,updated_at INTEGER,archived INTEGER,cwd TEXT)')
            db.execute('INSERT INTO threads VALUES (?,?,?,?,?,?)',(CHAT,'Remote fixture',str(rollout),int(time.time()),0,'/repo/project'))
        before={str(p.relative_to(self.home)):p.read_bytes()for p in self.home.rglob('*')if p.is_file()}
        env=dict(os.environ,CODEX_HOME=str(self.home),HOME=str(self.root))
        result=subprocess.run([sys.executable,'-I','-B','-c',bootstrap()],input=json.dumps(dict(nonce='fixture-nonce',completed=[])),text=True,capture_output=True,env=env,check=True)
        reply=json.loads(result.stdout.split('COFISH_REMOTE_V1 ')[-1]);self.assertEqual(reply['nonce'],'fixture-nonce')
        self.assertEqual(reply['tasks'][0]['project_name'],'未分组项目')
        after={str(p.relative_to(self.home)):p.read_bytes()for p in self.home.rglob('*')if p.is_file()}
        self.assertEqual(before,after,'Probe creates no remote scripts, database changes or caches')


if __name__=='__main__':unittest.main()
