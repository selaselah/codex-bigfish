import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from metadata import ProjectIndex, task_identity

CHAT='00000000-0000-4000-8000-000000000001'


class MetadataTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.home=Path(self.temp.name);self.db=sqlite3.connect(':memory:');self.addCleanup(self.db.close)
        self.db.execute('CREATE TABLE projects (id TEXT,name TEXT)')
        self.db.execute('CREATE TABLE project_roots (project_id TEXT,path TEXT)')
        self.db.executemany('INSERT INTO projects VALUES (?,?)',[('p1','CoFish'),('p2','Other')])
        self.db.executemany('INSERT INTO project_roots VALUES (?,?)',[('p1','/repo'),('p2','/repo/nested')])

    def test_explicit_project_keeps_worktrees_under_one_project(self):
        index=ProjectIndex(self.db,self.home)
        self.assertEqual(index.fields(dict(id=CHAT,project_id='p1',cwd='/worktrees/feature')),
                         dict(project_id='p1',project_name='CoFish'))

    def test_working_directory_never_implies_project_membership(self):
        index=ProjectIndex(self.db,self.home)
        for cwd in ('/repo','/repo/nested/child','/repository','/worktrees/wo','/worktrees/wo-k'):
            self.assertEqual(index.fields(dict(id=CHAT,cwd=cwd)),dict(project_id='unassigned',project_name='未分组项目'))
        self.assertEqual(index.fields(dict(id=CHAT)),dict(project_id='unassigned',project_name='未分组项目'))

    def test_modern_null_assignment_overrides_stale_legacy_membership(self):
        state={'thread-project-assignments':{CHAT:{'projectId':'p1'}},'thread-project-membership-host-ids':{CHAT:'local'}}
        (self.home/'.codex-global-state.json').write_text(json.dumps(state))
        index=ProjectIndex(self.db,self.home)
        self.assertEqual(index.fields(dict(id=CHAT,cwd='/repo'))['project_id'],'p1','An explicit legacy assignment still supports old schemas')
        for value in (None,'','deleted',[]):
            self.assertEqual(index.fields(dict(id=CHAT,project_id=value,cwd='/repo'))['project_id'],'unassigned')

    def test_explicit_pending_membership_migration_preserves_real_projects(self):
        owner=dict(userId='user',accountId='account')
        import hashlib
        scope=hashlib.sha256(json.dumps(['user','account'],separators=(',',':')).encode()).hexdigest()
        key='electron-owner-value:app-server-projects-migration-by-host:'+scope
        state={'environment-catalog-cache-v2':owner,key:{'local:'+str(self.home.resolve()):dict(threadAssignmentsMigrated=False)},
               'thread-project-assignments':{CHAT:{'projectId':'p1'}}}
        path=self.home/'.codex-global-state.json';path.write_text(json.dumps(state))
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT,project_id=None))['project_id'],'p1')
        state['projectless-thread-ids']=[CHAT];path.write_text(json.dumps(state))
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT,project_id=None))['project_id'],'unassigned')
        state['projectless-thread-ids']=[];state[key]['local:'+str(self.home.resolve())]['threadAssignmentsMigrated']=True;path.write_text(json.dumps(state))
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT,project_id=None))['project_id'],'unassigned')
        # A different account's migration cannot restore a stale assignment.
        state.pop(key);state['electron-owner-value:app-server-projects-migration-by-host:another-account']={'local:'+str(self.home.resolve()):dict(threadAssignmentsMigrated=False)};path.write_text(json.dumps(state))
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT,project_id=None))['project_id'],'unassigned')

    def test_projectless_cache_overrides_old_assignment_only_for_legacy_schema(self):
        state={'thread-project-assignments':{CHAT:{'projectId':'p1'}},'projectless-thread-ids':[CHAT]}
        (self.home/'.codex-global-state.json').write_text(json.dumps(state));index=ProjectIndex(self.db,self.home)
        self.assertEqual(index.fields(dict(id=CHAT,cwd='/repo'))['project_id'],'unassigned')
        self.assertEqual(index.fields(dict(id=CHAT,project_id='p2'))['project_id'],'p2','Modern membership takes priority over old projectless cache')

    def test_modern_project_catalog_never_revives_a_deleted_legacy_project(self):
        state={'local-projects':{'deleted':{'name':'Gone','rootPaths':['/repo']}},'thread-project-assignments':{CHAT:{'projectId':'deleted'}}}
        (self.home/'.codex-global-state.json').write_text(json.dumps(state))
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT,project_id='deleted'))['project_id'],'unassigned')
        self.db.execute('DROP TABLE projects')
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT))['project_name'],'Gone','Old installations retain explicit cached membership')

    def test_legacy_assignment_migration_and_remote_membership_isolation(self):
        state={'local-projects':{'old':{'name':'Old label','rootPaths':['/alternate']}},
               'app-server-project-id-by-legacy-project-id-by-host':{'local:'+str(self.home.resolve()):{'old':'p1'}},
               'thread-project-assignments':{CHAT:{'projectId':'old'}},'thread-project-membership-host-ids':{CHAT:'local'}}
        (self.home/'.codex-global-state.json').write_text(json.dumps(state))
        index=ProjectIndex(self.db,self.home)
        self.assertEqual(index.fields(dict(id=CHAT,cwd='/worktrees/different'))['project_id'],'p1')
        state['thread-project-membership-host-ids'][CHAT]='ssh:other'
        (self.home/'.codex-global-state.json').write_text(json.dumps(state))
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT))['project_id'],'unassigned')

    def test_missing_tables_and_corrupt_optional_cache_are_safe(self):
        self.db.execute('DROP TABLE projects');self.db.execute('DROP TABLE project_roots')
        (self.home/'.codex-global-state.json').write_text('bad')
        self.assertEqual(ProjectIndex(self.db,self.home).fields(dict(id=CHAT,cwd='/repo'))['project_name'],'未分组项目')

    def test_remote_identity_separates_same_chat_on_different_machines(self):
        self.assertEqual(task_identity('local',CHAT),CHAT)
        first=task_identity('ssh:alpha',CHAT)
        self.assertEqual(first,task_identity('ssh:alpha',CHAT))
        self.assertNotEqual(first,CHAT);self.assertNotEqual(first,task_identity('ssh:beta',CHAT))


if __name__=='__main__':unittest.main()
