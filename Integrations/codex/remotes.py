"""Bounded read-only SSH polling for saved Codex remote environments.

No discovery of unrelated SSH aliases, host-key acceptance, remote installation,
Codex start/restart, or local/remote Codex configuration writes.
"""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shlex
import signal
import subprocess
import threading
import time
import uuid
from urllib.parse import quote, unquote

from bridge import atomic_json, update
from metadata import label, task_identity

DESTINATION=re.compile(r'(?!-)[A-Za-z0-9_.@:\[\]-]{1,255}\Z')


def desktop_state(home):
    """Read bounded desktop preferences, never auth/device-key storage."""
    try:
        path=Path(home)/'.codex-global-state.json'
        if path.stat().st_size>16*1024*1024:return {}
        state=json.loads(path.read_text())
        return state if isinstance(state,dict)else {}
    except (OSError,ValueError):return {}


def saved_preference(state,name):
    # Modern desktop preferences are scoped to the cached current account.
    # Do not union similarly named keys belonging to other signed-in accounts.
    for version in ('environment-catalog-cache-v2','environment-catalog-cache-v1'):
        owner=state.get(version)
        if not isinstance(owner,dict)or not isinstance(owner.get('userId'),str)or not owner['userId']:
            continue
        account=owner.get('accountId')
        if account is not None and not isinstance(account,str):continue
        scope=hashlib.sha256(json.dumps([owner['userId'],account],separators=(',',':'),ensure_ascii=False).encode()).hexdigest()
        key='electron-account-remote-preference:'+name+':'+scope
        if key in state:return state[key]
        break
    return state.get(name)


def control_host_id(value):
    if not isinstance(value,str)or len(value)>256:return None
    value=unquote(value[len('remote-control:'):])if value.startswith('remote-control:')else value
    if not re.fullmatch(r'env_[A-Za-z0-9_-]{1,160}',value):return None
    return 'remote-control:'+quote(value,safe='')


def saved_control_hosts(home):
    """Discover saved Remote Control tabs without treating them as SSH hosts.

    These preferences identify registered environments, not a live connection
    or a source of remote chat messages. No credentials or network API access.
    """
    state=desktop_state(home);hosts={}
    def add(value,name=None):
        host=control_host_id(value)
        if not host or host in hosts or len(hosts)>=8:return
        hosts[host]=dict(host_id=host,host_name=label(name)or'远程环境 '+host.rsplit('_',1)[-1][-6:],status='unsupported')
    entries=saved_preference(state,'codex-managed-remote-connections')
    for item in entries if isinstance(entries,list)else []:
        if isinstance(item,dict)and item.get('source')=='remote-control':
            add(item.get('hostId')or item.get('envId'),item.get('displayName')or item.get('hostName'))
    selected=saved_preference(state,'selected-remote-host-id')
    add(selected)
    added=saved_preference(state,'added-remote-control-env-ids')
    for value in added if isinstance(added,list)else []:add(value)
    automatic=saved_preference(state,'remote-connection-auto-connect-by-host-id')
    for value,enabled in automatic.items()if isinstance(automatic,dict)else []:
        if isinstance(enabled,bool):add(value)
    return list(hosts.values())


def profiles(home, directory):
    """Compatibility with saved, including account-scoped, SSH profiles."""
    state=desktop_state(home)
    try:
        options=json.loads((Path(directory)/'codex-remotes.json').read_text())
        if not isinstance(options,dict):options={}
    except (OSError,ValueError):options={}
    result=[];seen=set()
    entries=saved_preference(state,'codex-managed-remote-connections')
    if not isinstance(entries,list):return []
    for item in entries:
        if not isinstance(item,dict):continue
        if item.get('source')=='remote-control'or control_host_id(item.get('hostId')):continue
        host=item.get('hostId');alias=item.get('alias') or item.get('sshAlias')
        destination=alias or item.get('hostname') or item.get('sshHost')
        if (not isinstance(host,str)or not host or len(host)>128 or host=='local' or host in seen
                or not isinstance(destination,str)or not DESTINATION.fullmatch(destination)):
            continue
        port=item.get('sshPort');identity=item.get('identity')
        if port is not None and (type(port)is not int or not 1<=port<=65535):continue
        if identity is not None:
            if not isinstance(identity,str)or len(identity)>1024:continue
            identity=str(Path(identity).expanduser())
            if not identity.startswith('/'):continue
        custom=options.get(host,{})
        if not isinstance(custom,dict):custom={}
        codex_home=custom.get('codex_home','')
        if not isinstance(codex_home,str)or len(codex_home)>1024:continue
        result.append(dict(host_id=host,host_name=label(item.get('displayName'))or label(destination),
                           destination=destination,port=None if alias else port,identity=None if alias else identity,
                           enabled=custom.get('enabled',True)is not False,codex_home=codex_home))
        seen.add(host)
        if len(result)>=8:break
    return result


def bootstrap():
    root=Path(__file__).resolve().parent
    sources={name:(root/(name+'.py')).read_text()for name in ('bridge','metadata','tasks','sessions','remotes','observe','remote_probe')}
    return ('import sys,json,types\n'
            'if sys.version_info < (3,9): raise SystemExit("CoFish remote reader requires Python3.9+")\n'
            'sources='+repr(sources)+'\n'
            'for name,source in sources.items():\n'
            ' module=types.ModuleType(name);sys.modules[name]=module;exec(source,module.__dict__)\n'
            'request=json.load(sys.stdin)\n'
            'result=sys.modules["remote_probe"].probe(request);result["nonce"]=request["nonce"]\n'
            'print("COFISH_REMOTE_V1 "+json.dumps(result,ensure_ascii=False))\n')


class RemoteMonitor:
    def __init__(self,home,directory,runner=None,desktop_reader=None):
        from desktop_ipc import DesktopRemoteReader
        self.home,self.directory=Path(home),Path(directory)
        self.runner=runner or self.query
        self.pool=ThreadPoolExecutor(max_workers=4,thread_name_prefix='cofish-remote')
        self.sources={};self.discovered=[];self.processes=set();self.lock=threading.Lock();self.closed=False;self.last=None
        self.desktop=desktop_reader or DesktopRemoteReader(home,directory=directory)
        self.desktop_sources={}

    def completed(self,host):
        try:
            path=self.directory/'codex-completed-tasks.json'
            if path.stat().st_size>16*1024*1024:return []
            result=[]
            for item in json.loads(path.read_text()).get('completed',[]):
                if isinstance(item,dict)and item.get('host_id')==host:
                    result.append(dict(source_chat_id=item.get('source_chat_id'),turn_id=item.get('turn_id')))
            return result[:128]
        except (OSError,ValueError,AttributeError,TypeError):return []

    def query(self,profile,completed):
        args=['/usr/bin/ssh','-T','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-o','UpdateHostKeys=no',
              '-o','ControlMaster=no','-o','ControlPath=none','-o','ControlPersist=no','-o','ConnectTimeout=5','-o','ConnectionAttempts=1']
        if profile['port']:args+=['-p',str(profile['port'])]
        if profile['identity']:args+=['-i',profile['identity']]
        args+=['--',profile['destination'],shlex.join(['python3','-I','-B','-c',bootstrap()])]
        tracked=[item['source_chat_id']for item in self.sources.get(profile['host_id'],{}).get('metadata',{}).values()]
        nonce=str(uuid.uuid4());request=json.dumps(dict(nonce=nonce,codex_home=profile['codex_home'],completed=completed,tracked=tracked)).encode()
        with self.lock:
            if self.closed:raise RuntimeError('closed')
            process=subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True)
            self.processes.add(process)
        try:
            try:output,error=process.communicate(request,timeout=8)
            except subprocess.TimeoutExpired:
                self.signal_owned(process,signal.SIGKILL);process.communicate(timeout=2);raise RuntimeError('ssh_timeout')
            if process.returncode or len(output)>16*1024*1024:raise RuntimeError('ssh_failed')
            for line in reversed(output.splitlines()):
                if line.startswith(b'COFISH_REMOTE_V1 '):
                    result=json.loads(line[len(b'COFISH_REMOTE_V1 '):])
                    if isinstance(result,dict)and result.get('nonce')==nonce:return result
            raise RuntimeError('invalid_remote_response')
        finally:
            with self.lock:self.processes.discard(process)

    def accept(self,source,result,now):
        from tasks import SESSION, clean
        profile=source['profile'];host=profile['host_id']
        if result.get('error')or not isinstance(result.get('now'),(int,float))or not math.isfinite(result['now']):
            raise RuntimeError('remote_unavailable')
        remote_now=result['now'];first=source.get('first_remote_now')
        if first is None:source['first_remote_now']=remote_now
        metadata={};active=set()
        for row in result.get('tasks',[])[:64]:
            if not isinstance(row,dict):continue
            chat=row.get('source_chat_id');turn=row.get('turn_id');state=row.get('state');at=row.get('source_at')
            if (not isinstance(chat,str)or not SESSION.fullmatch(chat)or not isinstance(turn,str)or not 0<len(turn)<=256
                    or state not in ('working','waiting','complete')or not isinstance(at,(int,float))or not math.isfinite(at)or at>remote_now+5 or state=='complete'and remote_now-at>3600):continue
            logical=task_identity(host,chat);key=(logical,turn,state,at)
            metadata[logical]=dict(host_id=host,host_name=profile['host_name'],source_chat_id=chat,
                project_id=clean(row.get('project_id'),256)or'unassigned',project_name=clean(row.get('project_name'),80)or'未分组项目',
                title=clean(row.get('title'),160)or'未命名任务',message=clean(row.get('message')),summary=clean(row.get('summary'),120),activity=clean(row.get('activity'),32),remote=True)
            if state=='complete':
                if first is None or at<source['first_remote_now']:
                    source['done'].add((logical,turn));continue
                if (logical,turn)in source['done']:continue
                # The task can finish entirely between polls. Establish only
                # this exact new turn before forwarding its completion.
                update(dict(hook_event_name='UserPromptSubmit',session_id=logical,turn_id=turn,host_id=host),self.directory,now,source='codex-remote-events',active_ttl=30)
                update(dict(hook_event_name='Stop',session_id=logical,turn_id=turn,host_id=host),self.directory,now,source='codex-remote-events')
                source['done'].add((logical,turn));continue
            active.add(logical)
            if key!=source['event_keys'].get(logical):
                source['stamps'][logical]=min(now,now-(remote_now-at));source['event_keys'][logical]=key
            update(dict(hook_event_name='UserPromptSubmit',session_id=logical,turn_id=turn,host_id=host),self.directory,now,
                   source='codex-remote-events',active_ttl=30,source_timestamp=source['stamps'][logical])
            if state=='waiting':update(dict(hook_event_name='PermissionRequest',session_id=logical,turn_id=turn,host_id=host),self.directory,now,
                   source='codex-remote-events',active_ttl=30,source_timestamp=source['stamps'][logical])
        for chat in source.get('active',set())-active:
            if chat not in metadata:update(dict(hook_event_name='SessionEnd',session_id=chat),self.directory,now,source='codex-remote-events')
        source['active']=active;source['metadata']=metadata;source['reads']=[]
        chats=[];seen=set()
        for row in result.get('chats',[]):
            if not isinstance(row,dict):continue
            chat=row.get('source_chat_id');created=row.get('created_at',0)
            if not isinstance(chat,str)or not SESSION.fullmatch(chat)or chat in seen:continue
            if not isinstance(created,(int,float))or not math.isfinite(created):created=0
            display=row.get('display_state');display_turn=row.get('display_turn_id')
            if display not in ('complete_read','complete_unread')or not isinstance(display_turn,str)or not 0<len(display_turn)<=256:display='idle';display_turn=''
            chats.append(dict(session_id=task_identity(host,chat),source_chat_id=chat,
                              host_id=host,host_name=profile['host_name'],
                              title=clean(row.get('title'),160)or'未命名聊天',
                              project_id=clean(row.get('project_id'),256)or'unassigned',
                              project_name=clean(row.get('project_name'),80)or'未分组项目',
                              created_at=created,state='idle',summary=clean(row.get('message'),120)or'暂无消息',
                              message=clean(row.get('message')),message_at=clean(row.get('message_at'),80),display_state=display,display_turn_id=display_turn))
            seen.add(chat)
        source['chats']=chats
        for row in result.get('read_completions',[])[:128]:
            if isinstance(row,dict)and isinstance(row.get('source_chat_id'),str)and SESSION.fullmatch(row['source_chat_id'])and isinstance(row.get('turn_id'),str)and 0<len(row['turn_id'])<=256:
                source['reads'].append(dict(session_id=task_identity(host,row['source_chat_id']),turn_id=row['turn_id']))
        source['status']='connected'

    def desktop_tick(self,now):
        results=self.desktop.read(self.discovered,now)
        wanted={p['host_id']for p in self.discovered}
        for host in list(self.desktop_sources):
            if host not in wanted:
                old=self.desktop_sources.pop(host)
                for chat in old.get('active',[]):update(dict(hook_event_name='SessionEnd',session_id=chat),self.directory,now,source='codex-remote-events')
        for profile in self.discovered:
            host=profile['host_id']
            source=self.desktop_sources.setdefault(host,dict(profile=profile,metadata={},reads=[],active=set(),done=set(),event_keys={},stamps={}))
            source['profile']=profile
            result=results.get(host,{})
            status=result.get('status','disconnected')
            source['issues']=[reason[:80] for reason in result.get('issues',[]) if isinstance(reason,str)][:16]
            if status in ('connected','loaded_only'):
                self.accept(source,result,now)
            else:
                for chat in source['active']:update(dict(hook_event_name='SessionEnd',session_id=chat),self.directory,now,source='codex-remote-events')
                source.update(active=set(),metadata={},reads=[])
            source['status']=status

    def tick(self,now=None):
        now=time.time()if now is None else now
        self.discovered=saved_control_hosts(self.home)
        self.desktop_tick(now)
        configured=profiles(self.home,self.directory);wanted={p['host_id']for p in configured}
        for host in list(self.sources):
            if host not in wanted:
                old=self.sources.pop(host)
                for chat in old.get('active',[]):update(dict(hook_event_name='SessionEnd',session_id=chat),self.directory,now,source='codex-remote-events')
        for profile in configured:
            host=profile['host_id'];source=self.sources.setdefault(host,dict(profile=profile,status='connecting',metadata={},reads=[],active=set(),done=set(),event_keys={},stamps={},next=0,future=None))
            previous=source['profile']
            if any(previous.get(key)!=profile.get(key)for key in ('destination','port','identity','enabled','codex_home')):
                for chat in source['active']:update(dict(hook_event_name='SessionEnd',session_id=chat),self.directory,now,source='codex-remote-events')
                source.update(active=set(),metadata={},chats=[],reads=[],next=0,status='connecting')
                source.pop('first_remote_now',None)
            source['profile']=profile
            future=source['future']
            if future and future.done():
                try:
                    result=future.result()
                    if profile['enabled']and source.get('future_profile')==profile:self.accept(source,result,now)
                except Exception:source['status']='error';source['reads']=[]
                source['future']=None;source['next']=now+5
            if not profile['enabled']:
                source['status']='disconnected';continue
            if not source['future']and now>=source['next']:
                source['future_profile']=dict(profile)
                source['future']=self.pool.submit(self.runner,profile,self.completed(host));source['next']=now+5
        hosts=[];metadata={};reads=[];chats=[]
        for source in list(self.sources.values())+list(self.desktop_sources.values()):
            profile=source['profile'];hosts.append(dict(host_id=profile['host_id'],host_name=profile['host_name'],status=source['status']))
            if source.get('issues'):hosts[-1]['issues']=source['issues']
            metadata.update(source['metadata']);reads+=source['reads']
            chats+=source.get('chats',[])
        known={host['host_id']for host in hosts}
        hosts += [host for host in self.discovered if host['host_id']not in known]
        try:
            sessions=json.loads((self.directory/'codex-sessions.json').read_text())
            visible=[(chat,state)for chat,state in sessions.items()if isinstance(state,dict)and state.get('expires_at',0)>now]
            visible.sort(key=lambda item:(item[1].get('state')=='waiting',item[1].get('updated_at',0)),reverse=True)
            keys=[chat for chat,state in visible if chat in metadata][:64]
            metadata={chat:metadata[chat]for chat in keys}
        except (OSError,ValueError,AttributeError,TypeError):metadata={}
        snapshot=dict(version=1,hosts=hosts,metadata=metadata,chats=chats,read_completions=reads[:128])
        if snapshot!=self.last:
            atomic_json(self.directory/'codex-remote-tasks.json',snapshot,ensure_ascii=False);self.last=snapshot

    def close(self,now=None):
        with self.lock:
            if self.closed:return
            self.closed=True
            for process in self.processes:
                self.signal_owned(process,signal.SIGTERM)
        self.desktop.close()
        self.pool.shutdown(wait=True,cancel_futures=True)
        sources=list(self.sources.values())+list(self.desktop_sources.values())
        for source in sources:
            for chat in source.get('active',[]):update(dict(hook_event_name='SessionEnd',session_id=chat),self.directory,now,source='codex-remote-events')
        atomic_json(self.directory/'codex-remote-tasks.json',dict(version=1,hosts=[dict(host_id=s['profile']['host_id'],host_name=s['profile']['host_name'],status='disconnected')for s in sources],metadata={},chats=[chat for s in sources for chat in s.get('chats',[])],read_completions=[]),ensure_ascii=False)

    @staticmethod
    def signal_owned(process,kind):
        if process.poll()is None:
            try:os.killpg(process.pid,kind)
            except ProcessLookupError:pass
