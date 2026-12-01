"""Executed in memory over an existing SSH configuration; reads Codex only."""
import json
import os
from pathlib import Path
import sqlite3
import time
from contextlib import closing


def probe(request):
    from tasks import local_threads, MessageTail
    from sessions import chat_directory
    from observe import Tail, timestamp
    now=time.time()
    home=Path(request.get('codex_home') or os.environ.get('CODEX_HOME') or str(Path.home()/'.codex')).expanduser()
    if not home.is_dir():
        return dict(error='missing_codex_home',now=now,tasks=[],read_completions=[])
    tasks=[]
    for chat,info in list(local_threads(home,now).items())[:64]:
        lifecycle=Tail(info['path']);records=lifecycle.initial()
        if not records:
            continue
        start=records[0];kind=start.get('payload',{}).get('type')
        if kind not in ('task_started','task_complete'):
            continue
        last=records[-1];at=timestamp(last);turn=start['payload'].get('turn_id')
        if not isinstance(turn,str) or not turn or now-at>3600:
            continue
        for record in records:lifecycle.advance(record)
        state=lifecycle.state
        if state not in ('complete','waiting','working'):continue
        public=MessageTail(info['path'],turn)
        # Do not scan historical completed conversations merely to list a host.
        if state!='complete' or now-at<30 or chat in request.get('tracked',[]):
            public.poll()
        tasks.append(dict(source_chat_id=chat,turn_id=turn,state=state,source_at=at,
                          title=info['title'],project_id=info['project_id'],project_name=info['project_name'],
                          message=public.message,summary=public.message if state=='complete' else public.summary,
                          activity=public.kind))
    reads=[]
    databases=sorted((p for p in home.glob('state_*.sqlite')if p.stem[6:].isdigit()),key=lambda p:int(p.stem[6:]),reverse=True)
    if databases:
        try:
            with closing(sqlite3.connect(databases[0].as_uri()+'?mode=ro',uri=True,timeout=.2))as db:
                db.execute('PRAGMA query_only=ON')
                for item in request.get('completed',[])[:128]:
                    if not isinstance(item,dict):continue
                    row=db.execute('SELECT first_unread_turn,last_published_turn FROM thread_read_receipts WHERE thread_id=?',(item.get('source_chat_id'),)).fetchone()
                    if row and row[0] is None and row[1]==item.get('turn_id'):
                        reads.append(dict(source_chat_id=item['source_chat_id'],turn_id=item['turn_id']))
        except sqlite3.Error:
            pass
    return dict(now=now,tasks=tasks,chats=chat_directory(home),read_completions=reads)
