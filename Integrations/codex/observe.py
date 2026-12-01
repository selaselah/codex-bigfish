#!/usr/bin/env python3
"""Compatibility adapter for desktop Codex lifecycle records (not a stable public API)."""
import argparse
from datetime import datetime, timedelta, timezone
import fcntl
import json
import os
from pathlib import Path
import re
import signal
import time

from bridge import STATE_DIR, atomic_json, update
from tasks import TaskCatalog
from remotes import RemoteMonitor

LIFECYCLE = {'task_started': 'UserPromptSubmit', 'task_complete': 'Stop',
             'turn_aborted': 'Interrupt', 'shutdown_complete': 'SessionEnd'}
WAIT_EVENTS = {'exec_approval_request', 'apply_patch_approval_request', 'request_user_input'}
INPUT_EVENTS = {'input_requested', 'input_result', 'input_answered'}
PROGRESS_EVENTS = WAIT_EVENTS | INPUT_EVENTS | {'item_completed', 'token_count'}
UUID = re.compile(r'([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.jsonl$')
MAX_RECORD = 32 * 1024 * 1024


def timestamp(record):
    try:
        return datetime.fromisoformat(record['timestamp'].replace('Z', '+00:00')).timestamp()
    except (ValueError, TypeError, KeyError):
        return 0


def event_record(line):
    # Narrow response compatibility: reduce input tool/reply records to IDs and
    # counts only. Questions, answers, arguments and outputs never leave here.
    if len(line)>MAX_RECORD:
        return None
    event=b'event_msg' in line[:160]
    if not event and (b'response_item' not in line[:160] or not any(tag in line for tag in
            (b'request_user_input',b'function_call_output',b'send_user_message_question_reply'))):return None
    try:
        record = json.loads(line)
        if record.get('type') == 'event_msg' and isinstance(record.get('payload'), dict):
            return record
        payload=record.get('payload',{});kind=payload.get('type')
        safe=None
        if record.get('type')!='response_item':return None
        if kind=='function_call' and str(payload.get('name','')).split('.')[-1] in ('request_user_input','request_user_input_async'):
            args=payload.get('arguments',{});args=json.loads(args) if isinstance(args,str) else args
            questions=args.get('questions',[]) if isinstance(args,dict) else []
            if isinstance(questions,list) and 0<len(questions)<=3:
                safe=dict(type='input_requested',call_id=payload.get('call_id'),questions=len(questions))
        elif kind=='function_call_output':
            output=payload.get('output');output=json.loads(output) if isinstance(output,str) else output
            if isinstance(output,dict) and any(key in output for key in ('accepted','answers','error')):
                safe=dict(type='input_result',call_id=payload.get('call_id'),pending=output.get('accepted') is True)
        elif kind=='message' and payload.get('role')=='user':
            answers=[]
            for part in payload.get('content',[]):
                text=part.get('text','') if isinstance(part,dict) else ''
                match=re.fullmatch(r'\s*<send_user_message_question_reply>\s*(.*?)\s*</send_user_message_question_reply>\s*',text,re.S)
                if not match:continue
                rows=json.loads(match.group(1))
                for row in rows[:3] if isinstance(rows,list) else []:
                    key=row.get('questionItemId') if isinstance(row,dict) else None
                    key=json.loads(key) if isinstance(key,str) else key
                    if isinstance(key,list) and len(key)==3 and key[0] in ('request_user_input','request_user_input_async'):
                        call,index=key[1:]
                        if isinstance(call,str) and 0<len(call)<=256 and type(index)is int and 0<=index<3:
                            answers.append(dict(call_id=call,index=index))
            if answers:safe=dict(type='input_answered',answers=answers)
        if safe:
            call=safe.get('call_id')
            if safe['type']!='input_answered' and (not isinstance(call,str) or not 0<len(call)<=256):return None
            if isinstance(payload.get('turn_id'),str):safe['turn_id']=payload['turn_id']
            return dict(timestamp=record.get('timestamp'),type='event_msg',payload=safe)
    except (ValueError, AttributeError, TypeError):
        pass
    return None


class Tail:
    def __init__(self, path):
        self.path = path
        self.session = UUID.search(path.name).group(1)
        self.offset = 0
        self.inode = None
        self.turn = ''
        self.active = False
        self.last_event = None
        self.pending_inputs = {}
        self.state = 'idle'

    def initial(self):
        """Find the latest lifecycle boundary backwards, without replaying old turns."""
        size = self.path.stat().st_size
        end = size
        committed_size = size
        suffix = b''
        progress = None
        boundary=None
        recovery=[]
        has_input=False
        with self.path.open('rb') as stream:
            while end > 0:
                start = max(0, end - 256 * 1024)
                stream.seek(start)
                chunk = stream.read(end - start) + suffix
                lines = chunk.split(b'\n')
                if end == size and lines[-1]:
                    committed_size = size - len(lines[-1])
                    lines.pop()  # Read the unfinished append again on the next poll.
                suffix = lines.pop(0) if start else b''
                for line in reversed(lines):
                    record = event_record(line)
                    if record and progress is None and record['payload'].get('type') in PROGRESS_EVENTS-INPUT_EVENTS:
                        progress = record
                        recovery.append(record)
                    if record and record['payload'].get('type') in INPUT_EVENTS and len(recovery)<256:
                        recovery.append(record);has_input=True
                    if record and record['payload'].get('type') in LIFECYCLE:
                        kind=record['payload']['type']
                        if boundary is None:
                            boundary=record
                            if kind=='task_complete':recovery.append(record);continue
                        if kind=='task_complete':continue
                        self.offset=committed_size;self.inode=self.path.stat().st_ino
                        if (kind=='task_started' and boundary['payload'].get('turn_id') and
                                boundary['payload'].get('turn_id')!=record['payload'].get('turn_id')):return [boundary]
                        if kind=='task_started' and has_input:
                            return [record]+list(reversed(recovery))
                        if boundary['payload']['type']!='task_started':return [boundary]
                        # Recover a long-running old-origin turn from a recent
                        # progress heartbeat, never from a historical completion.
                        same_turn = progress and (not progress['payload'].get('turn_id') or
                            progress['payload'].get('turn_id') == record['payload'].get('turn_id'))
                        return [record, progress] if record['payload']['type']=='task_started' and same_turn else [record]
                end = start
        self.offset = committed_size
        self.inode = self.path.stat().st_ino
        return []

    def read(self):
        stat = self.path.stat()
        if self.inode != stat.st_ino or stat.st_size < self.offset:
            self.turn = ''
            self.active = False
            self.pending_inputs.clear();self.state='idle'
            return self.initial()
        records = []
        with self.path.open('rb') as stream:
            stream.seek(self.offset)
            while True:
                line = stream.readline(MAX_RECORD + 1)
                if not line:
                    break
                if not line.endswith(b'\n'):
                    # Wait for an incomplete append. Skip oversized complete records safely.
                    if len(line) <= MAX_RECORD:
                        break
                    while line and not line.endswith(b'\n'):
                        line = stream.readline(MAX_RECORD + 1)
                    self.offset = stream.tell()
                    continue
                self.offset = stream.tell()
                record = event_record(line)
                if record:
                    records.append(record)
        return records

    def advance(self, record):
        """Pure lifecycle transition, shared with the read-only SSH probe."""
        payload = record['payload']
        kind = payload.get('type')
        event = LIFECYCLE.get(kind)
        turn = str(payload.get('turn_id') or payload.get('root_turn_id') or self.turn)
        if kind!='task_started' and self.turn and turn and self.turn!=turn:return None
        if kind == 'task_started':
            self.turn,self.active=turn,True;self.pending_inputs.clear()
        elif kind in LIFECYCLE:
            if kind=='task_complete' and self.pending_inputs:event='PermissionRequest'
            else:self.active=False;self.pending_inputs.clear()
        elif self.active and kind in INPUT_EVENTS:
            call=payload.get('call_id')
            if kind=='input_requested':self.pending_inputs[call]=set(range(payload['questions']))
            elif kind=='input_result':
                if call not in self.pending_inputs:return None
                if not payload['pending']:self.pending_inputs.pop(call)
            else:
                matched=False
                for answer in payload['answers']:
                    indices=self.pending_inputs.get(answer['call_id'])
                    if indices is not None:
                        matched=True;indices.discard(answer['index'])
                        if not indices:self.pending_inputs.pop(answer['call_id'])
                if not matched:return None
            event='PermissionRequest' if self.pending_inputs else 'PostToolUse'
        elif self.active and kind in WAIT_EVENTS:
            event = 'PermissionRequest'
        elif self.active and kind in ('item_completed', 'token_count'):
            event = 'PermissionRequest' if self.pending_inputs else 'PostToolUse'
        if not event:return None
        self.state={'PermissionRequest':'waiting','UserPromptSubmit':'working','PostToolUse':'working','Stop':'complete'}.get(event,'idle')
        return event,turn

    def consume(self, record, state_dir, now=None, initial=False):
        now=time.time() if now is None else now
        result=self.advance(record)
        if not result:return
        event,turn=result;kind=record['payload'].get('type');event_time=timestamp(record)
        self.last_event = {'event': kind, 'at': event_time, 'session_id': self.session}
        # Never celebrate a historical completion when the observer starts.
        if initial and (now - event_time > 3600 or
                        (kind != 'task_started' and not (self.active and (kind in PROGRESS_EVENTS or event=='PermissionRequest')))):
            return
        update({'hook_event_name': event, 'session_id': self.session, 'turn_id': turn},
               state_dir, now=event_time if initial else now, source='codex-rollout-events')


def candidates(codex_home):
    # Include yesterday's sessions so crossing midnight does not lose a running chat.
    roots = set()
    for clock in (datetime.now(), datetime.now(timezone.utc)):
        for days in (0, 1):
            date = clock - timedelta(days=days)
            roots.add(codex_home / 'sessions' / date.strftime('%Y/%m/%d'))
    return [path for root in roots if root.exists()
            for path in root.glob('rollout-*.jsonl') if UUID.search(path.name)]


def run(codex_home, state_dir, once=False):
    state_dir.mkdir(parents=True, exist_ok=True)
    with (state_dir / 'codex-observer.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit('The desktop observer is already running.')
        running = True

        def stop(*_):
            nonlocal running
            running = False

        signal.signal(signal.SIGTERM, stop)
        signal.signal(signal.SIGINT, stop)
        tails = {}
        catalog = TaskCatalog(codex_home, state_dir)
        remotes = RemoteMonitor(codex_home,state_dir)
        next_discovery = 0
        try:
            while running:
                now = time.time()
                if now >= next_discovery:
                    # Recent database entries include older-origin chats still
                    # working today, which date-directory discovery misses.
                    for path in {p.resolve() for p in candidates(codex_home) + catalog.refresh(now)}:
                        if UUID.search(path.name).group(1) in catalog.internal_sessions:
                            continue
                        if path not in tails:
                            tail = tails[path] = Tail(path)
                            for record in tail.initial():
                                tail.consume(record, state_dir, now, initial=True)
                    next_discovery = now + 5
                for tail in list(tails.values()):
                    try:
                        for record in tail.read():
                            tail.consume(record, state_dir)
                    except FileNotFoundError:
                        tails.pop(tail.path, None)
                        update({'hook_event_name': 'SessionEnd', 'session_id': tail.session}, state_dir,
                               source='codex-rollout-events')
                events = [tail.last_event for tail in tails.values() if tail.last_event]
                remotes.tick(now)
                catalog.publish(now)
                atomic_json(state_dir / 'codex-observer.json', {
                    'pid': os.getpid(), 'updated_at': time.time(), 'source': 'local-rollout-events',
                    'status': 'running', 'run_id': os.environ.get('COFISH_OBSERVER_RUN_ID', ''),
                    'version': os.environ.get('COFISH_OBSERVER_BUILD', ''),
                    'watched_sessions': len(tails),
                    'last_event': max(events, key=lambda e: e['at'], default=None),
                })
                if once:
                    break
                time.sleep(1)
        finally:
            remotes.close()
            if not once:
                # Clear only sessions this observer had seen actively working.
                for tail in tails.values():
                    if tail.active:
                        update({'hook_event_name': 'SessionEnd', 'session_id': tail.session}, state_dir,
                               source='codex-rollout-events')
                catalog.publish()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--codex-home', type=Path,
                        default=Path(os.environ.get('CODEX_HOME', Path.home() / '.codex')))
    parser.add_argument('--state-dir', type=Path, default=STATE_DIR)
    parser.add_argument('--once', action='store_true')
    args = parser.parse_args()
    run(args.codex_home, args.state_dir, args.once)


if __name__ == '__main__':
    main()
