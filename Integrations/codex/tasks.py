"""Local task titles and public assistant messages for the native task list.

This is a read-only compatibility adapter for Codex's local storage, not a
public API. Never copy user prompts, reasoning, command text or tool output.
"""
import json
from contextlib import closing
from pathlib import Path
import re
import sqlite3
import time

from bridge import atomic_json
from metadata import ProjectIndex, local_contexts, is_internal_thread

SESSION = re.compile(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
MAX_SCAN = 2 * 1024 * 1024
MAX_PREVIEW = 600


def clean(value, limit=MAX_PREVIEW):
    return ' '.join(value.split())[:limit] if isinstance(value, str) else ''


def text_content(value):
    if isinstance(value, str):
        return clean(value)
    if not isinstance(value, list):
        return ''
    return clean(' '.join(p.get('text', '') for p in value if isinstance(p, dict)
                          and p.get('type') in ('output_text', 'text')
                          and isinstance(p.get('text'), str)))


def local_threads(home, now=None, *, excluded=None):
    """Read only the metadata columns needed by the local task list."""
    home = Path(home)
    now = time.time() if now is None else now
    result = {}
    databases = sorted(home.glob('state_*.sqlite'),
                       key=lambda p: int(p.stem[6:]) if p.stem[6:].isdigit() else -1,
                       reverse=True)
    for path in databases:
        try:
            with closing(sqlite3.connect(path.as_uri() + '?mode=ro', uri=True, timeout=.2)) as db:
                db.execute('PRAGMA query_only=ON')
                columns = {r[1] for r in db.execute('PRAGMA table_info(threads)')}
                if not {'id', 'title', 'rollout_path', 'updated_at', 'archived'} <= columns:
                    continue
                optional = [n for n in ('name', 'agent_role', 'source', 'cwd', 'project_id') if n in columns]
                projects = ProjectIndex(db, home)
                sql = ('SELECT id,title,rollout_path,' +
                       ','.join(optional + ['updated_at']) +
                       ' FROM threads WHERE archived=0 AND updated_at>=? '
                       'ORDER BY updated_at DESC LIMIT 256')
                for row in db.execute(sql, (now - 172800,)):
                    item = dict(zip(['id', 'title', 'rollout_path'] + optional + ['updated_at'], row))
                    if not isinstance(item['id'], str) or not SESSION.fullmatch(item['id']):
                        continue
                    if is_internal_thread(item):
                        if excluded is not None:
                            excluded.add(item['id'])
                        continue
                    rollout = Path(item['rollout_path']).resolve()
                    if not rollout.is_relative_to((home / 'sessions').resolve()) or not rollout.is_file():
                        continue
                    result[item['id']] = dict(title=clean(item.get('name') or item['title'], 160),
                                              path=rollout, named=bool(clean(item.get('name'),160)),
                                              host_id='local',host_name='本机',source_chat_id=item['id'],
                                              **projects.fields(item))
            break
        except (OSError, sqlite3.Error, TypeError, ValueError):
            continue
    # App title changes also appear in this append-only index. Prefer its
    # latest title over generated/older database metadata.
    try:
        path = home / 'session_index.jsonl'
        with path.open('rb') as stream:
            start = max(0, path.stat().st_size - 4 * MAX_SCAN)
            stream.seek(start)
            if start:
                stream.readline()
            for line in stream:
                try:
                    item = json.loads(line)
                    if (item.get('id') in result and not result[item['id']]['named']
                            and clean(item.get('thread_name'), 160)):
                        result[item['id']]['title'] = clean(item['thread_name'], 160)
                except (ValueError, AttributeError):
                    continue
    except OSError:
        pass
    return result


class MessageTail:
    def __init__(self, path, turn=''):
        self.path = Path(path)
        self.turn = turn
        self.offset = 0
        self.inode = None
        self.message = ''
        self.message_at = ''
        self.summary = ''
        self.kind = 'thinking'
        self.at = ''

    def consume(self, record):
        payload = record.get('payload', {})
        if not isinstance(payload, dict):
            return
        kind = payload.get('type')
        if record.get('type') == 'event_msg' and kind == 'task_started':
            self.turn = str(payload.get('turn_id') or '')
            self.message = ''
            self.message_at = ''
            self.summary = '正在思考'
            self.kind = 'thinking'
            self.at = str(record.get('timestamp') or '')
            return
        turn = payload.get('turn_id') or payload.get('root_turn_id')
        if turn and self.turn and turn != self.turn:
            return
        item = None
        if record.get('type') == 'event_msg' and kind == 'item_completed':
            item = payload.get('item')
        elif record.get('type') == 'event_msg' and kind == 'agent_message':
            item = dict(type='AgentMessage', content=payload.get('message'))
        elif record.get('type') == 'event_msg' and kind == 'agent_reasoning':
            item = dict(type='Reasoning')
        elif record.get('type') == 'response_item':
            if kind == 'message' and payload.get('role') == 'assistant':
                item = dict(type='AgentMessage', content=payload.get('content'))
            elif kind in ('reasoning', 'custom_tool_call', 'function_call'):
                item = dict(type='Reasoning' if kind == 'reasoning' else 'ToolStarted')
        if not isinstance(item, dict):
            return
        tag = item.get('type')
        if tag == 'AgentMessage':
            message = text_content(item.get('content'))
            if not message:
                return
            self.message = self.summary = message
            self.message_at = str(record.get('timestamp') or '')
            self.kind = 'message'
        else:
            hints = {'Reasoning': ('thinking', '正在思考'),
                     'CommandExecution': ('command', '已运行命令'),
                     'FileChange': ('file', '已更新文件'),
                     'ToolStarted': ('tool', '正在使用工具'),
                     'Extension': ('tool', '已使用工具')}
            if tag not in hints:
                return
            self.kind, self.summary = hints[tag]
        self.at = str(record.get('timestamp') or '')

    def poll(self):
        try:
            stat = self.path.stat()
            if self.inode != stat.st_ino or stat.st_size < self.offset:
                self.message = self.summary = ''
                self.message_at = ''
                self.offset = max(0, stat.st_size - MAX_SCAN)
                self.inode = stat.st_ino
                first = True
            else:
                first = False
            with self.path.open('rb') as stream:
                stream.seek(self.offset)
                if first and self.offset:
                    stream.readline()
                while True:
                    line = stream.readline(MAX_SCAN + 1)
                    if not line:
                        break
                    if not line.endswith(b'\n'):
                        if len(line) <= MAX_SCAN:
                            break
                        while line and not line.endswith(b'\n'):
                            line = stream.readline(MAX_SCAN + 1)
                        self.offset = stream.tell()
                        continue
                    self.offset = stream.tell()
                    try:
                        self.consume(json.loads(line))
                    except (ValueError, TypeError, AttributeError):
                        continue
        except OSError:
            pass


class TaskCatalog:
    def __init__(self, home, directory):
        self.home, self.directory = Path(home), Path(directory)
        self.metadata, self.tails = {}, {}
        self.internal_sessions = set()
        self.next_refresh = 0
        self.last = None
        self.chat_metadata, self.last_chats = [], None
        from sessions import ChatPreviewCache
        self.chat_previews=ChatPreviewCache()

    def refresh(self, now):
        if now >= self.next_refresh:
            self.metadata = local_threads(self.home, now, excluded=self.internal_sessions)
            from sessions import chat_directory
            self.chat_metadata = chat_directory(self.home,self.chat_previews)
            self.next_refresh = now + 5
        return [v['path'] for v in self.metadata.values()]

    def read_completions(self, sessions):
        """Acknowledge only exact turns positively marked read by local Codex.

        Retained notices outlive lifecycle TTLs, so also check their archive.
        Missing/unsupported/locked storage and missing unread-map entries are
        never evidence of reading. No Codex state is modified.
        """
        candidates = set()
        acknowledged = set()

        def add(chat, turn):
            if (isinstance(chat, str) and SESSION.fullmatch(chat)
                    and isinstance(turn, str) and 0 < len(turn) <= 256):
                candidates.add((chat, turn))

        for chat, state in sessions.items():
            if isinstance(state, dict) and state.get('state') == 'complete' and state.get('host_id','local')=='local':
                add(chat, state.get('turn_id'))
        try:
            path = self.directory / 'codex-completed-tasks.json'
            if path.stat().st_size <= 16 * 1024 * 1024:
                archive = json.loads(path.read_text())
                acknowledged = {key for key in archive.get('acknowledged', []) if isinstance(key, str)}
                for item in archive.get('completed', []):
                    if isinstance(item, dict) and item.get('retained') is True and item.get('state') == 'complete' and (item.get('host_id')or'local')=='local':
                        add(item.get('chat_id'), item.get('turn_id'))
        except (OSError, ValueError, AttributeError, TypeError):
            pass
        candidates = {(chat, turn) for chat, turn in candidates if chat + '\n' + turn not in acknowledged}
        if not candidates:
            return []
        # Never fall back to an older database's potentially stale receipts.
        databases = sorted((p for p in self.home.glob('state_*.sqlite') if p.stem[6:].isdigit()),
                           key=lambda p: int(p.stem[6:]), reverse=True)
        if not databases:
            return []
        read = set()
        try:
            with closing(sqlite3.connect(databases[0].as_uri() + '?mode=ro', uri=True, timeout=.2)) as db:
                db.execute('PRAGMA query_only=ON')
                columns = {r[1] for r in db.execute('PRAGMA table_info(thread_read_receipts)')}
                if not {'thread_id', 'first_unread_turn', 'last_published_turn'} <= columns:
                    return []
                chats = sorted({chat for chat, turn in candidates})
                for start in range(0, len(chats), 128):
                    batch = chats[start:start + 128]
                    sql = ('SELECT thread_id,last_published_turn FROM thread_read_receipts '
                           'WHERE first_unread_turn IS NULL AND thread_id IN (' + ','.join('?' for _ in batch) + ')')
                    for chat, turn in db.execute(sql, batch):
                        if (chat, turn) in candidates:
                            read.add((chat, turn))
        except (OSError, sqlite3.Error, TypeError, ValueError):
            return []
        # Drain large retained archives over successive polls, within the
        # existing native snapshot budget. Unity persists exact-turn tombstones.
        return [dict(session_id=chat, turn_id=turn) for chat, turn in sorted(read)[:64]]

    def publish(self, now=None):
        now = time.time() if now is None else now
        self.refresh(now)
        try:
            sessions = json.loads((self.directory / 'codex-sessions.json').read_text())
        except (OSError, ValueError):
            sessions = {}
        tasks = []
        if not isinstance(sessions, dict):
            sessions = {}
        try:
            path=self.directory/'codex-remote-tasks.json'
            remote=json.loads(path.read_text())if path.stat().st_size<=16*1024*1024 else {}
            if not isinstance(remote,dict):remote={}
        except (OSError,ValueError):remote={}
        foreign=remote.get('metadata',{})
        if not isinstance(foreign,dict):foreign={}
        for session, state in sessions.items():
            if not SESSION.fullmatch(session) or not isinstance(state, dict):
                continue
            # Old lifecycle records must not re-enter via the missing-metadata
            # fallback after their worker rollout has been excluded above.
            if state.get('host_id', 'local') == 'local' and session in self.internal_sessions:
                continue
            if not isinstance(state.get('expires_at'), (int, float)) or state['expires_at'] <= now:
                continue
            if state.get('state') not in ('working', 'waiting', 'complete'):
                continue
            info = foreign.get(session) if state.get('host_id','local')!='local' else self.metadata.get(session,{})
            if not isinstance(info,dict):continue
            if info.get('path'):
                tail = self.tails.get(session)
                if not tail or tail.path != info['path']:
                    tail = self.tails[session] = MessageTail(info['path'], state.get('turn_id', ''))
                tail.poll()
            else:
                tail = None
            default = {'working': '正在思考', 'waiting': '等你回复', 'complete': '本回合结束'}[state['state']]
            summary = tail.summary if tail and tail.summary else default
            if state['state'] == 'waiting':
                summary = '等你回复'
            elif state['state'] == 'complete':
                summary = tail.message if tail and tail.message else '本回合结束'
            if info.get('remote'):
                summary=info.get('message')if state['state']=='complete'else info.get('summary')
                if not summary:summary=default
            if state['state']=='waiting':summary='等你回复'
            turn = state.get('turn_id')
            tasks.append(dict(session_id=session,
                              turn_id=turn[:256] if isinstance(turn, str) else '',
                              title=info.get('title') or '未命名任务',
                              summary=clean(summary, 120), message=clean(info.get('message'))if info.get('remote')else tail.message if tail else '',
                              activity=clean(info.get('activity'),32)if info.get('remote')else tail.kind if tail else 'status',
                              updated_at=state.get('updated_at', 0),
                              message_at=tail.message_at if tail else '',
                              activity_at=tail.at if tail else '',
                              state=state['state'], expires_at=state['expires_at'],
                              host_id=info.get('host_id','local'),host_name=info.get('host_name','本机'),
                              source_chat_id=info.get('source_chat_id',session),
                              project_id=info.get('project_id','unassigned'),project_name=info.get('project_name','未分组项目')))
        tasks.sort(key=lambda t: (t['state'] == 'waiting', t['updated_at']), reverse=True)
        tasks = tasks[:64]
        self.tails = {k: v for k, v in self.tails.items() if any(t['session_id'] == k for t in tasks)}
        hosts=remote.get('hosts',[]);reads=remote.get('read_completions',[])
        retained=[]
        try:
            archive=self.directory/'codex-completed-tasks.json'
            if archive.stat().st_size<=16*1024*1024:
                retained=[item['chat_id']for item in json.loads(archive.read_text()).get('completed',[])
                          if isinstance(item,dict)and isinstance(item.get('chat_id'),str)and SESSION.fullmatch(item['chat_id'])and (item.get('host_id')or'local')=='local'][:128]
        except (OSError,ValueError,TypeError,AttributeError):pass
        snapshot = dict(version=3, tasks=tasks, hosts=[dict(host_id='local',host_name='本机',status='connected')]+(hosts[:8]if isinstance(hosts,list)else[]),
                        contexts=local_contexts(self.home,retained),
                        read_completions=(self.read_completions(sessions)+(reads[:64]if isinstance(reads,list)else[]))[:128])
        chats = dict(version=1, chats=self.chat_metadata +
                     (remote.get('chats', []) if isinstance(remote.get('chats'), list) else []),
                     hosts=snapshot['hosts'])
        if chats != self.last_chats:
            self.directory.mkdir(parents=True, exist_ok=True)
            atomic_json(self.directory / 'codex-chat-catalog.json', chats, ensure_ascii=False)
            self.last_chats = chats
        # Keep the full task list under the existing reader budget as metadata
        # grows. Shorten exported previews, never drop source identities/tasks.
        while len(json.dumps(snapshot,ensure_ascii=False).encode())>256*1024:
            longest=max(tasks,key=lambda task:len(task['message']),default=None)
            if not longest or not longest['message']:break
            longest['message']=longest['message'][:-64]
        if snapshot != self.last:
            self.directory.mkdir(parents=True, exist_ok=True)
            atomic_json(self.directory / 'codex-tasks.json', snapshot, ensure_ascii=False)
            self.last = snapshot
        return tasks
