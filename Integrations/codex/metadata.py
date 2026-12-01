"""Read-only project labels; never export repository URLs, credentials or prompts."""
import json
import hashlib
from pathlib import Path
import sqlite3
import uuid


def label(value, limit=80):
    return ' '.join(value.split())[:limit] if isinstance(value, str) else ''


def is_internal_thread(item):
    """Recognize worker metadata without guessing from a title or its absence."""
    if item.get('agent_role'):
        return True
    source = item.get('source')
    if isinstance(source, str):
        try:
            source = json.loads(source)
        except ValueError:
            pass
    return source == 'subagent' or isinstance(source, dict) and 'subagent' in source


def task_identity(host, chat):
    """Keep local IDs compatible; namespace every remote chat by its source."""
    uuid.UUID(chat)
    return chat if host == 'local' else str(uuid.uuid5(uuid.NAMESPACE_URL, 'cofish:' + host + '/' + chat))


class ProjectIndex:
    def __init__(self, db, home):
        self.projects, self.assignments, self.projectless = {}, {}, set()
        self.migrating_assignments = False
        modern_projects = False
        home = Path(home)
        try:
            for key, name in db.execute('SELECT id,name FROM projects LIMIT 1024'):
                if isinstance(key, str):
                    self.projects[key] = label(name) or '未命名项目'
            modern_projects = True
        except sqlite3.Error:
            pass  # Older Codex versions have no project tables.
        try:
            path = home / '.codex-global-state.json'
            if path.stat().st_size > 16 * 1024 * 1024:
                return
            state = json.loads(path.read_text())
            legacy = state.get('local-projects', {})
            migrations = state.get('app-server-project-id-by-legacy-project-id-by-host', {})
            migrated = migrations.get('local:' + str(home.resolve()), {})
            if not isinstance(migrated, dict):
                migrated = {}
            migration_state = state.get('app-server-projects-migration-by-host', {})
            for version in ('environment-catalog-cache-v2', 'environment-catalog-cache-v1'):
                owner = state.get(version)
                if not isinstance(owner, dict) or not isinstance(owner.get('userId'), str) or not owner['userId']:
                    continue
                account = owner.get('accountId')
                if account is not None and not isinstance(account, str):
                    continue
                scope = hashlib.sha256(json.dumps([owner['userId'], account], separators=(',', ':'), ensure_ascii=False).encode()).hexdigest()
                migration_state = state.get('electron-owner-value:app-server-projects-migration-by-host:' + scope, migration_state)
                break
            host_migration = migration_state.get('local:' + str(home.resolve()), {}) if isinstance(migration_state, dict) else {}
            self.migrating_assignments = isinstance(host_migration, dict) and host_migration.get('threadAssignmentsMigrated') is False
            for key, project in legacy.items() if isinstance(legacy, dict) else []:
                if not isinstance(project, dict):
                    continue
                actual = migrated.get(key, key)
                if not isinstance(actual, str):
                    continue
                if not modern_projects:
                    self.projects.setdefault(actual, label(project.get('name')) or '未命名项目')
            projectless = state.get('projectless-thread-ids', [])
            if isinstance(projectless, list):
                self.projectless = {chat for chat in projectless if isinstance(chat, str)}
            memberships = state.get('thread-project-membership-host-ids', {})
            assignments = state.get('thread-project-assignments', {})
            if isinstance(assignments, dict) and isinstance(memberships, dict):
                for chat, assignment in assignments.items():
                    if (not isinstance(assignment, dict) or memberships.get(chat, 'local') != 'local'
                            or assignment.get('projectKind', 'local') != 'local'):
                        continue
                    key = assignment.get('projectId')
                    actual = migrated.get(key, key) if isinstance(key, str) else None
                    if actual in self.projects:
                        self.assignments[chat] = actual
        except (OSError, ValueError, TypeError, AttributeError):
            pass

    def fields(self, item):
        # NULL is authoritative after migration. While Desktop explicitly says
        # its membership migration is pending, preserve explicit legacy links;
        # the column can be NULL for every chat, including real project members.
        if 'project_id' in item:
            key = item['project_id']
            if key in (None, '') and self.migrating_assignments and item['id'] not in self.projectless:
                key = self.assignments.get(item['id'])
        else:
            key = None if item['id'] in self.projectless else self.assignments.get(item['id'])
        if isinstance(key, str) and key in self.projects:
            return dict(project_id=key, project_name=self.projects[key])
        return dict(project_id='unassigned', project_name='未分组项目')


def local_contexts(home, chats):
    """Retained cards need project metadata even after their event TTL expires."""
    home=Path(home);databases=sorted((p for p in home.glob('state_*.sqlite')if p.stem[6:].isdigit()),key=lambda p:int(p.stem[6:]),reverse=True)
    if not databases or not chats:return []
    from contextlib import closing
    try:
        with closing(sqlite3.connect(databases[0].as_uri()+'?mode=ro',uri=True,timeout=.2))as db:
            db.execute('PRAGMA query_only=ON')
            columns={r[1]for r in db.execute('PRAGMA table_info(threads)')}
            if 'id'not in columns:return []
            optional=[key for key in ('cwd','project_id')if key in columns];fields=['id']+optional
            chats=list(dict.fromkeys(chats))[:128];index=ProjectIndex(db,home);result=[]
            for row in db.execute('SELECT '+','.join(fields)+' FROM threads WHERE id IN ('+','.join('?'for _ in chats)+')',chats):
                item=dict(zip(fields,row));result.append(dict(session_id=item['id'],source_chat_id=item['id'],host_id='local',host_name='本机',**index.fields(item)))
            return result
    except (OSError,sqlite3.Error,ValueError,TypeError):return []
