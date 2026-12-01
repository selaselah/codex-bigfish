import json
from pathlib import Path
import tempfile
import unittest
import sqlite3
import time
from datetime import datetime, timezone

from observe import Tail, event_record, timestamp
from bridge import update
from tasks import TaskCatalog

SID='00000000-0000-4000-8000-000000000001'

def event(kind,turn='one',at='2026-11-11T12:00:00Z'):
    return dict(type='event_msg',timestamp=at,payload=dict(type=kind,turn_id=turn))

def response(kind,**fields):
    return dict(type='response_item',timestamp='2026-11-11T12:00:01Z',payload=dict(type=kind,**fields))

def request(call='call_one',questions=1,name='request_user_input_async'):
    return response('function_call',name=name,call_id=call,arguments=json.dumps(dict(questions=[dict(title='PRIVATE QUESTION',options=['PRIVATE OPTION'])]*questions)))

def reply(call='call_one',indices=(0,)):
    rows=[dict(questionItemId=json.dumps(['request_user_input_async',call,i]),answer='PRIVATE ANSWER')for i in indices]
    return response('message',role='user',content=[dict(type='input_text',text='<send_user_message_question_reply>\n'+json.dumps(rows)+'\n</send_user_message_question_reply>')])

class AttentionTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=Path(self.temp.name)
        self.path=self.root/('rollout-2026-11-11T12-00-00-'+SID+'.jsonl');self.path.write_text('');self.tail=Tail(self.path)

    def consume(self,record,initial=False):
        safe=event_record(json.dumps(record).encode())
        if safe:self.tail.consume(safe,self.root,now=timestamp(record)+10,initial=initial)
        p=self.root/'codex-sessions.json'
        return json.loads(p.read_text()).get(SID,{}).get('state')if p.exists()else None

    def test_async_request_survives_accepted_output_and_background_progress(self):
        self.consume(event('task_started'))
        self.assertEqual(self.consume(request()),'waiting')
        accepted=response('function_call_output',call_id='call_one',output=json.dumps(dict(accepted=True)))
        self.assertEqual(self.consume(accepted),'waiting')
        for kind in ('item_completed','token_count'):
            self.assertEqual(self.consume(event(kind)),'waiting')
        self.assertEqual(self.consume(reply(call='stale_call')),'waiting')
        self.assertEqual(self.consume(reply()),'working')
        for p in self.root.glob('*.json'):
            self.assertNotIn('PRIVATE',p.read_text())

    def test_partial_answers_and_two_pending_requests(self):
        self.consume(event('task_started'));self.consume(request(questions=2));self.consume(request(call='call_two'))
        self.assertEqual(self.consume(reply(indices=(0,))),'waiting')
        self.assertEqual(self.consume(reply(indices=(1,))),'waiting')
        self.assertEqual(self.consume(reply(call='call_two')),'working')

    def test_sync_answers_and_rejected_request_resume_without_false_completion(self):
        for output in [dict(answers={'q':'PRIVATE ANSWER'}),dict(accepted=False),dict(error='PRIVATE ERROR')]:
            self.consume(event('task_started'));self.consume(request(name='functions.request_user_input'))
            self.assertEqual(self.consume(response('function_call_output',call_id='other',output=json.dumps(output))),'waiting')
            self.assertEqual(self.consume(response('function_call_output',call_id='call_one',output=json.dumps(output))),'working')

    def test_restart_pending_and_completed_while_question_is_open(self):
        records=[event('task_started'),request(),response('function_call_output',call_id='call_one',output='{"accepted":true}'),event('token_count'),event('task_complete')]
        self.path.write_text(''.join(json.dumps(r)+'\n'for r in records))
        recovered=self.tail.initial()
        for record in recovered:self.tail.consume(record,self.root,now=timestamp(records[-1])+10,initial=True)
        self.assertEqual(self.tail.state,'waiting');self.assertTrue(self.tail.active)
        self.assertEqual(json.loads((self.root/'state.json').read_text())['state'],'waiting')
        self.assertNotIn('action',json.loads((self.root/'state.json').read_text()))
        self.assertEqual(self.consume(reply()),'working')
        self.assertEqual(self.consume(event('task_complete')),'complete')

    def test_restart_after_answer_does_not_resurrect_wait_and_old_turn_ignored(self):
        records=[event('task_started'),request(),reply(),event('token_count'),event('task_complete')]
        self.path.write_text(''.join(json.dumps(r)+'\n'for r in records))
        for r in self.tail.initial():self.tail.advance(r)
        self.assertEqual(self.tail.state,'complete');self.assertEqual(self.tail.pending_inputs,{})
        self.consume(event('task_started',turn='two'))
        self.assertEqual(self.consume(event('request_user_input',turn='one')),'working')

    def test_hook_async_and_native_wait_records_remain_compatible(self):
        update(dict(hook_event_name='PreToolUse',session_id=SID,tool_name='request_user_input_async'),self.root,now=100)
        self.assertEqual(json.loads((self.root/'state.json').read_text())['state'],'waiting')
        self.consume(event('task_started'));self.assertEqual(self.consume(event('exec_approval_request')),'waiting')
        self.assertEqual(self.consume(event('item_completed')),'working')

    def test_malformed_and_ordinary_response_never_become_attention(self):
        for r in [response('message',role='assistant',content=[dict(text='<send_user_message_question_reply>[]</send_user_message_question_reply>')]),
                  response('function_call',name='other_tool',call_id='x',arguments='request_user_input'),
                  response('function_call',name='request_user_input_async',arguments='not json'),
                  response('message',role='user',content=[dict(text=None)]),
                  response('function_call_output',call_id='other',output='{"ordinary":"PRIVATE TOOL OUTPUT"}')]:
            self.assertIsNone(event_record(json.dumps(r).encode()))

    def test_restart_with_missing_new_start_never_reuses_an_old_question(self):
        records=[event('task_started',turn='old'),request(),event('task_complete',turn='new')]
        self.path.write_text(''.join(json.dumps(r)+'\n'for r in records))
        for r in self.tail.initial():self.tail.advance(r)
        self.assertEqual(self.tail.state,'complete');self.assertFalse(self.tail.pending_inputs)

    def test_abort_and_new_turn_clear_pending_and_stale_answers(self):
        self.consume(event('task_started'));self.consume(request())
        self.assertIsNone(self.consume(event('turn_aborted')))
        self.consume(event('task_started',turn='new'))
        self.assertEqual(self.consume(reply()),'working')
        self.assertFalse(self.tail.pending_inputs)

    def test_remote_probe_recovers_pending_question_purely_readonly(self):
        from remote_probe import probe
        home=self.root/'codex';folder=home/'sessions';folder.mkdir(parents=True)
        path=folder/self.path.name;now=time.time()
        records=[event('task_started'),request(),response('function_call_output',call_id='call_one',output='{"accepted":true}'),event('token_count'),event('task_complete')]
        for r in records:r['timestamp']=datetime.now(timezone.utc).isoformat()
        path.write_text(''.join(json.dumps(r)+'\n'for r in records))
        with sqlite3.connect(home/'state_5.sqlite')as db:
            db.execute('CREATE TABLE threads (id TEXT,title TEXT,rollout_path TEXT,updated_at INTEGER,archived INTEGER,cwd TEXT)')
            db.execute('INSERT INTO threads VALUES (?,?,?,?,?,?)',(SID,'Pending fixture',str(path),int(now),0,'/repo/project'))
        before={str(p.relative_to(home)):p.read_bytes()for p in home.rglob('*')if p.is_file()}
        result=probe(dict(codex_home=str(home)))
        self.assertEqual(result['tasks'][0]['state'],'waiting')
        self.assertNotIn('PRIVATE',json.dumps(result))
        self.assertEqual(before,{str(p.relative_to(home)):p.read_bytes()for p in home.rglob('*')if p.is_file()})

    def test_remote_wait_summary_overrides_generic_tool_progress(self):
        state=self.root/'remote-state';state.mkdir();now=time.time()
        update(dict(hook_event_name='PermissionRequest',session_id=SID,turn_id='one',host_id='ssh:fixture'),state,now=now)
        (state/'codex-remote-tasks.json').write_text(json.dumps(dict(metadata={SID:dict(host_id='ssh:fixture',host_name='Fixture',source_chat_id=SID,remote=True,summary='正在使用工具',title='Waiting')})))
        task=TaskCatalog(self.root/'missing-home',state).publish(now)[0]
        self.assertEqual(task['state'],'waiting');self.assertEqual(task['summary'],'等你回复')

if __name__=='__main__':unittest.main()
