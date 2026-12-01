"""Read-only chat directory, separate from expiring task notifications.

Public titles, projects and the latest public assistant message are read.
Listing an old chat never marks it read or creates task lifecycle events.
"""
from contextlib import closing
import json
import math
from pathlib import Path
import sqlite3

from metadata import ProjectIndex, is_internal_thread


def public_message(record):
    """Accept only the same public assistant formats as the active reader."""
    from tasks import text_content, clean
    if not isinstance(record, dict) or not isinstance(record.get('payload'), dict):
        return None
    payload=record['payload'];kind=payload.get('type');content=None
    if payload.get('channel') in ('analysis','reasoning') or payload.get('phase')=='analysis':return None
    if record.get('type')=='response_item' and kind=='message' and payload.get('role')=='assistant':
        content=payload.get('content')
    elif record.get('type')=='event_msg':
        if kind=='agent_message':content=payload.get('message')
        elif kind=='item_completed':
            item=payload.get('item')
            if isinstance(item,dict) and item.get('type')=='AgentMessage':content=item.get('content')
    message=text_content(content)
    return dict(message=message,message_at=clean(record.get('timestamp'),80)) if message else None


def reverse_records(stream):
    """Walk backwards with bounded memory, including across large tool rows."""
    from tasks import MAX_SCAN
    stream.seek(0,2);cursor=stream.tell();carry=b'';discard=False
    if cursor:
        stream.seek(cursor-1);discard=stream.read(1)!=b'\n' # Incomplete append is not a published message.
    while cursor:
        start=max(0,cursor-65536);stream.seek(start);block=stream.read(cursor-start);cursor=start
        if discard:
            boundary=block.rfind(b'\n')
            if boundary<0:continue
            block=block[:boundary+1];discard=False
        parts=(block+carry).split(b'\n');carry=parts[0]
        for line in reversed(parts[1:]):
            if len(line)>MAX_SCAN:continue
            # Avoid JSON-decoding the usual tool/command/reasoning records.
            if not any(tag in line for tag in (b'"assistant"',b'"AgentMessage"',b'"agent_message"',b'"task_complete"',b'"task_started"',b'"turn_aborted"',b'"task_interrupted"')):continue
            try:yield json.loads(line)
            except (ValueError,UnicodeDecodeError):continue
        if len(carry)>MAX_SCAN:carry=b'';discard=True
    if carry and not discard:
        try:yield json.loads(carry)
        except (ValueError,UnicodeDecodeError):pass


class ChatPreviewCache:
    """Unchanged files need only a stat; changed files search newest first."""
    def __init__(self):self.entries={}

    def get(self,path):
        try:
            stat=path.stat();stamp=(stat.st_ino,stat.st_size,stat.st_mtime_ns)
            previous=self.entries.get(path)
            if previous and previous[0]==stamp:return previous[1]
            preview={}
            with path.open('rb') as stream:
                for record in reverse_records(stream):
                    payload=record.get('payload',{}) if isinstance(record,dict) else {}
                    if isinstance(record,dict) and isinstance(payload,dict) and record.get('type')=='event_msg' and 'last_turn_state'not in preview:
                        kind=payload.get('type');turn=payload.get('turn_id')
                        if kind in ('task_complete','task_started','turn_aborted','task_interrupted'):
                            preview['last_turn_state']='complete' if kind=='task_complete' else 'other'
                            if isinstance(turn,str)and 0<len(turn)<=256:preview['last_turn_id']=turn
                    value=public_message(record)
                    if value:preview.update(value);break
            self.entries[path]=(stamp,preview);return preview
        except OSError:return {}


def completion_receipts(db,completed):
    """Only an exact completed/published turn can receive a read status."""
    result={}
    try:
        columns={r[1]for r in db.execute('PRAGMA table_info(thread_read_receipts)')}
        if not {'thread_id','first_unread_turn','last_published_turn'}<=columns:return result
        chats=list(completed)
        for start in range(0,len(chats),128):
            batch=chats[start:start+128]
            for chat,unread,published in db.execute('SELECT thread_id,first_unread_turn,last_published_turn FROM thread_read_receipts WHERE thread_id IN ('+','.join('?'for _ in batch)+')',batch):
                if not isinstance(published,str)or published!=completed.get(chat):continue
                if unread is None:status='complete_read'
                elif isinstance(unread,str)and 0<len(unread)<=256:status='complete_unread'
                else:continue
                result[chat]=dict(display_state=status,display_turn_id=published)
    except (sqlite3.Error,TypeError,ValueError):pass
    return result


def chat_directory(home,previews=None):
    from tasks import SESSION, clean
    home = Path(home)
    previews=previews or ChatPreviewCache();used=set()
    databases = sorted((p for p in home.glob('state_*.sqlite') if p.stem[6:].isdigit()),
                       key=lambda p: int(p.stem[6:]), reverse=True)
    for path in databases:
        try:
            with closing(sqlite3.connect(path.as_uri() + '?mode=ro', uri=True, timeout=.2)) as db:
                db.execute('PRAGMA query_only=ON')
                columns = {r[1] for r in db.execute('PRAGMA table_info(threads)')}
                if not {'id', 'title', 'archived'} <= columns:
                    continue
                optional = [n for n in ('name', 'agent_role', 'source', 'cwd', 'project_id', 'created_at', 'rollout_path') if n in columns]
                projects = ProjectIndex(db, home)
                chats = []; named = set();completed={}
                # No recency cutoff, active-task limit or rollout-file filter:
                # idle/read chats and metadata-only chats belong in the List.
                for row in db.execute('SELECT id,title,' + ','.join(optional or ['archived']) +
                                      ' FROM threads WHERE archived=0'):
                    item = dict(zip(['id', 'title'] + (optional or ['archived']), row))
                    chat = item.get('id')
                    if not isinstance(chat, str) or not SESSION.fullmatch(chat) or is_internal_thread(item):
                        continue
                    created = item.get('created_at', 0)
                    if not isinstance(created, (int, float)) or not math.isfinite(created):
                        created = 0
                    preview={}
                    if isinstance(item.get('rollout_path'),str) and item['rollout_path']:
                        rollout=Path(item['rollout_path']).resolve()
                        if rollout.is_relative_to((home/'sessions').resolve()):
                            preview=previews.get(rollout);used.add(rollout)
                    if preview.get('last_turn_state')=='complete'and preview.get('last_turn_id'):completed[chat]=preview['last_turn_id']
                    chats.append(dict(session_id=chat, source_chat_id=chat,
                                      title=clean(item.get('name') or item.get('title'), 160) or '未命名聊天',
                                      host_id='local', host_name='本机', created_at=created,
                                      state='idle', summary=clean(preview.get('message'),120)or'暂无消息',
                                      message=preview.get('message',''),message_at=preview.get('message_at',''),display_state='idle',
                                      **projects.fields(item)))
                    if clean(item.get('name'),160): named.add(chat)
                # Match the existing title adapter, including renamed old chats.
                by_id={item['session_id']:item for item in chats}
                for chat,status in completion_receipts(db,completed).items():by_id[chat].update(status)
                try:
                    index=home/'session_index.jsonl'
                    with index.open('rb') as stream:
                        start=max(0,index.stat().st_size-8*1024*1024);stream.seek(start)
                        if start:stream.readline()
                        for line in stream:
                            try:
                                item=json.loads(line);chat=item.get('id');title=clean(item.get('thread_name'),160)
                                if chat in by_id and chat not in named and title:by_id[chat]['title']=title
                            except (ValueError,AttributeError,TypeError):continue
                except OSError:pass
                # Creation order is independent of state/updated_at/token traffic.
                chats.sort(key=lambda item: (-item['created_at'], item['session_id']))
                previews.entries={p:v for p,v in previews.entries.items()if p in used}
                return chats
        except (OSError, sqlite3.Error, TypeError, ValueError):
            continue
    return []
