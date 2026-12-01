import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

from sessions import chat_directory,ChatPreviewCache
from tasks import TaskCatalog
from metadata import task_identity
from remotes import RemoteMonitor


class SessionDirectoryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name) / 'codex'; self.home.mkdir()
        self.state = Path(self.temp.name) / 'state'; self.state.mkdir()
        self.db = self.home / 'state_5.sqlite'
        with sqlite3.connect(self.db) as db:
            db.execute('CREATE TABLE threads(id TEXT,title TEXT,name TEXT,cwd TEXT,created_at INTEGER,updated_at INTEGER,archived INTEGER,agent_role TEXT)')
            db.executemany('INSERT INTO threads VALUES(?,?,?,?,?,?,?,?)',
                           [(self.sid(n), f'Chat {n}', None, '/repo/CoFish', n, 1, 0, None) for n in range(300)])

    @staticmethod
    def sid(n): return f'00000000-0000-4000-8000-{n:012d}'

    def test_all_ages_idle_read_and_metadata_only_without_rollouts(self):
        before = self.db.read_bytes(); rows = chat_directory(self.home)
        self.assertEqual(len(rows), 300)
        self.assertEqual(rows[0]['session_id'], self.sid(299))
        self.assertTrue(all(r['state'] == 'idle' for r in rows))
        self.assertTrue(all(r['project_id']=='unassigned'for r in rows),'A shared cwd does not create a CoFish project')
        catalog = TaskCatalog(self.home, self.state)
        self.assertEqual(catalog.publish(10**9), [])
        self.assertEqual(len(json.loads((self.state/'codex-chat-catalog.json').read_text())['chats']), 300)
        self.assertEqual(json.loads((self.state/'codex-tasks.json').read_text())['tasks'], [])
        self.assertFalse((self.state/'state.json').exists())
        self.assertFalse((self.state/'codex-sessions.json').exists())
        self.assertEqual(before, self.db.read_bytes())

    def test_directory_uses_real_membership_and_keeps_projectless_chats_unassigned(self):
        with sqlite3.connect(self.db)as db:
            db.execute('ALTER TABLE threads ADD COLUMN project_id TEXT')
            db.execute('CREATE TABLE projects(id TEXT,name TEXT)')
            db.execute('INSERT INTO projects VALUES("p1","Real project")')
            db.execute('UPDATE threads SET project_id="p1" WHERE id=?',(self.sid(2),))
        (self.home/'.codex-global-state.json').write_text(json.dumps({'thread-project-assignments':{self.sid(3):{'projectId':'p1'}}}))
        rows={r['session_id']:r for r in chat_directory(self.home)}
        self.assertEqual(rows[self.sid(2)]['project_name'],'Real project')
        self.assertEqual(rows[self.sid(3)]['project_id'],'unassigned')
        self.assertEqual(len(rows),300)

    def test_progress_never_reorders_directory_archive_and_subagents_excluded(self):
        first = [r['session_id'] for r in chat_directory(self.home)]
        with sqlite3.connect(self.db) as db:
            db.execute('UPDATE threads SET updated_at=9999999999 WHERE id=?', (self.sid(2),))
        self.assertEqual(first, [r['session_id'] for r in chat_directory(self.home)])
        with sqlite3.connect(self.db) as db:
            db.execute('UPDATE threads SET archived=1 WHERE id=?', (self.sid(2),))
            db.execute('UPDATE threads SET agent_role="subagent" WHERE id=?', (self.sid(3),))
        self.assertEqual(len(chat_directory(self.home)), 298)

    def test_remote_idle_directory_uses_namespaced_ids_without_lifecycle_events(self):
        monitor = RemoteMonitor(self.home, self.state); self.addCleanup(monitor.close)
        host = 'ssh:fixture'; source = dict(profile=dict(host_id=host, host_name='Remote'), done=set(),event_keys={},stamps={})
        monitor.accept(source, dict(now=100,tasks=[],read_completions=[],chats=chat_directory(self.home)), 100)
        self.assertEqual(len(source['chats']),300)
        self.assertEqual(source['chats'][0]['session_id'],task_identity(host,self.sid(299)))
        self.assertEqual(source['chats'][0]['source_chat_id'],self.sid(299))
        row=chat_directory(self.home)[0];row.update(message='远程的最近公开回复',message_at='2026-11-12T08:00:00Z')
        monitor.accept(source,dict(now=101,tasks=[],read_completions=[],chats=[row]),101)
        self.assertEqual(source['chats'][0]['summary'],'远程的最近公开回复')
        self.assertEqual(source['chats'][0]['message_at'],'2026-11-12T08:00:00Z')
        row.update(display_state='complete_read',display_turn_id='exact-turn')
        monitor.accept(source,dict(now=102,tasks=[],read_completions=[],chats=[row]),102)
        self.assertEqual(source['chats'][0]['display_state'],'complete_read')
        self.assertEqual(source['chats'][0]['display_turn_id'],'exact-turn')
        self.assertFalse((self.state/'codex-sessions.json').exists())
        self.assertFalse((self.state/'state.json').exists())

    def test_explicit_internal_source_excluded_even_without_agent_role(self):
        with sqlite3.connect(self.db) as db:
            db.execute('ALTER TABLE threads ADD COLUMN source TEXT')
            db.execute('UPDATE threads SET source=?,title=? WHERE id=?',
                       (json.dumps(dict(subagent=dict(other='guardian'))),'Guardian review',self.sid(2)))
            db.execute('UPDATE threads SET source=?,title=? WHERE id=?',('cli','Guardian review',self.sid(3)))
        rows=chat_directory(self.home)
        self.assertEqual(len(rows),299)
        self.assertNotIn(self.sid(2),[r['session_id']for r in rows])
        self.assertIn(self.sid(3),[r['session_id']for r in rows],'Never filter a human chat by its title')

    def rollout(self,*records):
        folder=self.home/'sessions';folder.mkdir(exist_ok=True);path=folder/'idle.jsonl'
        path.write_text(''.join(json.dumps(r,ensure_ascii=False)+'\n' for r in records))
        with sqlite3.connect(self.db)as db:
            if 'rollout_path'not in {r[1]for r in db.execute('PRAGMA table_info(threads)')}:db.execute('ALTER TABLE threads ADD COLUMN rollout_path TEXT')
            db.execute('UPDATE threads SET rollout_path=? WHERE id=?',(str(path),self.sid(2)))
        return path

    @staticmethod
    def reply(text):return dict(type='response_item',timestamp='2026-11-12T08:00:00Z',payload=dict(type='message',role='assistant',content=[dict(type='output_text',text=text)]))

    def test_idle_preview_is_latest_public_reply_not_last_tool_or_new_turn(self):
        self.rollout(self.reply('较早回复'),self.reply('最新的公开回复'),
                     dict(type='event_msg',payload=dict(type='task_started',turn_id='next')),
                     dict(type='response_item',payload=dict(type='message',role='user',content='PRIVATE PROMPT')),
                     dict(type='response_item',payload=dict(type='message',role='assistant',channel='analysis',content='PRIVATE ANALYSIS')),
                     dict(type='response_item',payload=dict(type='reasoning',content='PRIVATE REASONING')),
                     dict(type='response_item',payload=dict(type='function_call_output',output='PRIVATE TOOL')))
        cat=TaskCatalog(self.home,self.state);self.assertEqual(cat.publish(10**9),[])
        data=json.loads((self.state/'codex-chat-catalog.json').read_text());row=next(r for r in data['chats']if r['session_id']==self.sid(2))
        self.assertEqual(row['summary'],'最新的公开回复');self.assertEqual(row['message'],'最新的公开回复');self.assertEqual(row['state'],'idle')
        self.assertNotIn('PRIVATE',json.dumps(data));self.assertFalse((self.state/'state.json').exists())

    def test_reverse_search_crosses_large_tool_rows_and_ignores_partial_append(self):
        path=self.rollout(self.reply('旧聊天的最后回复🐟'))
        with path.open('a')as stream:
            stream.write(json.dumps(dict(type='response_item',payload=dict(type='function_call_output',output='x'*(3*1024*1024))))+'\n')
            stream.write(json.dumps(self.reply('尚未完整发布'))[:-3])
        preview=ChatPreviewCache().get(path)
        self.assertEqual(preview['message'],'旧聊天的最后回复🐟')

    def test_unchanged_file_cached_append_truncation_and_replacement_refresh(self):
        path=self.rollout(self.reply('第一条'));cache=ChatPreviewCache();self.assertEqual(cache.get(path)['message'],'第一条')
        with patch.object(Path,'open',side_effect=AssertionError('unchanged rollout reopened')):
            self.assertEqual(cache.get(path)['message'],'第一条')
        with path.open('a')as stream:stream.write(json.dumps(dict(type='event_msg',payload=dict(type='agent_message',message='第二条')))+'\n')
        self.assertEqual(cache.get(path)['message'],'第二条')
        self.rollout(dict(type='event_msg',payload=dict(type='item_completed',item=dict(type='AgentMessage',content='重写后'))))
        self.assertEqual(cache.get(path)['message'],'重写后')
        replacement=path.with_suffix('.new');replacement.write_text(json.dumps(self.reply('替换后'))+'\n');replacement.replace(path)
        self.assertEqual(cache.get(path)['message'],'替换后')

    def test_external_rollout_never_read_and_missing_reply_is_honest(self):
        self.rollout(self.reply('旧消息'));external=Path(self.temp.name)/'private.jsonl';external.write_text(json.dumps(self.reply('EXTERNAL SECRET'))+'\n')
        with sqlite3.connect(self.db)as db:db.execute('UPDATE threads SET rollout_path=? WHERE id=?',(str(external),self.sid(2)))
        rows=chat_directory(self.home);row=next(r for r in rows if r['session_id']==self.sid(2))
        self.assertEqual(row['summary'],'暂无消息');self.assertEqual(row['message'],'')
        self.assertNotIn('EXTERNAL',json.dumps(rows))

    def receipts(self,unread,published='one'):
        with sqlite3.connect(self.db)as db:
            db.execute('CREATE TABLE IF NOT EXISTS thread_read_receipts(thread_id TEXT PRIMARY KEY,first_unread_turn TEXT,last_published_turn TEXT)')
            db.execute('INSERT OR REPLACE INTO thread_read_receipts VALUES(?,?,?)',(self.sid(2),unread,published))

    def completion(self,turn='one'):
        return dict(type='event_msg',payload=dict(type='task_complete',turn_id=turn))

    def test_completed_read_status_requires_exact_completion_and_changes_without_new_message(self):
        path=self.rollout(self.reply('完成了'),self.completion());stamp=path.stat().st_mtime_ns
        self.receipts('one');cache=ChatPreviewCache()
        get=lambda:next(r for r in chat_directory(self.home,cache)if r['session_id']==self.sid(2))
        self.assertEqual(get()['display_state'],'complete_unread')
        self.receipts(None);self.assertEqual(get()['display_state'],'complete_read')
        self.assertEqual(get()['display_turn_id'],'one');self.assertEqual(path.stat().st_mtime_ns,stamp)
        self.receipts(None,'newer');self.assertEqual(get()['display_state'],'idle','A read receipt for another turn is not evidence')

    def test_no_read_inference_from_missing_receipt_or_new_turn(self):
        self.rollout(self.reply('完成了'),self.completion())
        get=lambda:next(r for r in chat_directory(self.home)if r['session_id']==self.sid(2))
        self.assertEqual(get()['display_state'],'idle')
        self.receipts(None)
        self.rollout(self.reply('完成了'),self.completion(),dict(type='event_msg',payload=dict(type='task_started',turn_id='two')))
        self.assertEqual(get()['display_state'],'idle','Starting another turn invalidates the old completion classification')
        self.rollout(self.reply('新回合正在处理'))
        self.assertEqual(get()['display_state'],'idle','A public message alone does not prove completion')


if __name__ == '__main__': unittest.main()
