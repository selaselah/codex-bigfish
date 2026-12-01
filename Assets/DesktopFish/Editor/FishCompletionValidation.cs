using System;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;

namespace DesktopFish.Editor
{
    public static class FishCompletionValidation
    {
        [Serializable] sealed class Snapshot { public FishTaskItem[] tasks; }
        [Serializable] sealed class LegacyArchive { public int version=1; public FishTaskItem[] completed; public string[] acknowledged=Array.Empty<string>(); }
        static readonly string[] IDs={"00000000-0000-4000-8000-000000000101","00000000-0000-4000-8000-000000000102","00000000-0000-4000-8000-000000000103"};
        static readonly string DirectoryPath=Path.GetFullPath("work/cooker-pile-275");
        static void Require(bool value,string reason){if(!value)throw new InvalidOperationException(reason);}
        static FishTaskItem Item(int i,string state="working",string turn="turn-1",double stamp=100)
            => new FishTaskItem {session_id=IDs[i],turn_id=turn,title="示例任务 "+(i+1),summary=state=="complete"?"结果已经准备好了":"正在处理任务",message="验证消息",state=state,expires_at=stamp+3600,updated_at=stamp};
        static string Json(params FishTaskItem[] items)=>JsonUtility.ToJson(new Snapshot {tasks=items});

        public static void Run()
        {
            Directory.CreateDirectory(DirectoryPath);
            string path=Path.Combine(DirectoryPath,"ledger-test-"+Guid.NewGuid().ToString("N")+".json");
            var ledger=new FishTaskLedger(path);
            Require(ledger.Update(Json(Item(0),Item(1),Item(2)),101),"Read active snapshot");
            Require(ledger.Active.Count==3&&ledger.Completed.Count==0,"Work count excludes completed notices");
            Require(ledger.Active.All(task=>task.chat_id==task.session_id),"Serialized active rows keep a valid original chat ID");
            var parent=new GameObject("Completion fixture");var model=new GameObject("Model").transform;model.SetParent(parent.transform,false);
            try {using(var station=new FishWorkStation(model,Shader.Find("DesktopFish/WorkProps"),269,0)) {
                int baseMeshes=station.OwnedMeshCount;
                station.Tick(1,1,3,true);station.BindTasks(ledger.Active);
                var surviving=station.CookerHitAreaAt(0);
                var done=Item(1,"complete",stamp:102);done.expires_at=114;
                ledger.Update(Json(Item(0),done,Item(2)),103);
                Require(ledger.Active.Count==2&&ledger.Completed.Count==1,"Exactly one distinct retained completion");
                string id=ledger.Completed[0].session_id;
                Require(id!=IDs[1]&&ledger.Completed[0].chat_id==IDs[1],"Notice identity must not replace chat identity");
                string beforeSelection=ledger.Json;
                Require(ledger.ChatIdForTask(IDs[0])==IDs[0],"Working cooker selects its own stable chat card");
                Require(ledger.ChatIdForTask(id)==IDs[1]&&ledger.ChatIdForTask(IDs[1])==IDs[1],"Rice notification UUID and original chat UUID both select the green chat card");
                Require(ledger.ChatIdForTask(null)==null&&ledger.ChatIdForTask(Guid.NewGuid().ToString())==null,"Missing or stale prop identity selects nothing");
                Require(ledger.Json==beforeSelection&&ledger.Completed.Count==1,"Selecting a prop card is read-only and does not acknowledge the rice result");
                station.SyncCompletedTasks(ledger.Completed,2);station.Tick(2,1,2,true);station.BindTasks(ledger.Active);
                Require(station.CookerCount==2&&station.RiceBurstCount==1&&station.CompletedTaskIdAt(0)==id,"Only the finished task pops into its own bowl");
                Require(station.CookerHitAreaAt(0)==surviving,"Keep surviving cooker identity");
                ledger.Update(Json(Item(0),done,Item(2)),104);Require(ledger.Completed[0].session_id==id,"Duplicate completion does not add bowls");
                // The lifecycle source has expired; this is not an acknowledgement.
                ledger.Update(Json(),4000);station.SyncCompletedTasks(ledger.Completed,100);station.Tick(100,0,0);
                Require(station.RiceBurstCount==1&&station.Visible,"Bowl remains indefinitely with no work or transient effect");
                var reloaded=new FishTaskLedger(path);Require(reloaded.Completed.Count==1&&reloaded.Completed[0].session_id==id,"Restart restores unacknowledged completion identity");
                station.Tick(1000,0,0);Physics.SyncTransforms();
                var box=(BoxCollider)station.CompletedTaskHitAreaAt(0);Vector3 center=box.transform.TransformPoint(box.center);
                Require(station.TryGetCookerTask(new Ray(center+Vector3.forward,Vector3.back),out string selected)&&selected==id,"Settled bowl keeps its own actual collider/ray target");
                ledger.Acknowledge(id);station.SyncCompletedTasks(ledger.Completed,1001);station.Tick(1001,0,0);
                Require(station.RiceBurstCount==0&&station.OwnedMeshCount==baseMeshes,"Acknowledgement removes bowl and all owned completion meshes");
                ledger.Update(Json(done),103);Require(ledger.Completed.Count==0,"Still-published old completion must not resurrect after acknowledgement");
                var next=Item(1,"working","turn-2",5000);ledger.Update(Json(next),5001);
                Require(ledger.Active.Count==1,"Acknowledged old turn cannot hide new work in the same chat");
                next.state="complete";ledger.Update(Json(next),5002);Require(ledger.Completed.Count==1&&ledger.Completed[0].session_id!=id,"Next turn gets an independent completion");
                ledger.Update(Json(done),103);Require(ledger.Completed.Count==1,"Old duplicate cannot remove or duplicate newer completion");
                var again=new FishTaskLedger(path);Require(again.Completed.Count==1&&again.Completed[0].turn_id=="turn-2","Persist both acknowledgement tombstone and next completed turn");
                ledger.Acknowledge(ledger.Completed[0].session_id);Require(new FishTaskLedger(path).Completed.Count==0,"Acknowledged completion stays removed across restart");
                string continuedPath=Path.Combine(DirectoryPath,"continued-"+Guid.NewGuid().ToString("N")+".json");
                var both=new FishTaskLedger(continuedPath);both.Update(Json(Item(0,"complete","old",100)),101);
                station.SyncCompletedTasks(both.Completed,2000);station.Tick(2000,0,0);Physics.SyncTransforms();
                Require(station.RiceBurstCount==1&&station.CompletedTaskHitAreaAt(0).gameObject.activeInHierarchy,"Restored bowls settle immediately instead of replaying their burst");
                string oldToken=both.Completed[0].session_id;
                both.Update(Json(Item(0,"working","new",200)),201);
                Require(both.Active.Count==1&&both.Completed.Count==0,"Continuing a chat replaces its completion with one active record");
                Require(both.ChatIdForTask(oldToken)==null&&both.ChatIdForTask(IDs[0])==IDs[0],"A stale bowl token cannot select another turn after its chat resumes");
                station.SyncCompletedTasks(both.Completed,2001);station.Tick(2001,1,1,true);station.BindTasks(both.Active);
                Require(station.RiceBurstCount==0&&station.CookerCount==1,"Same chat has a working cooker instead of an old rice bowl");
                both.Update(Json(Item(0,"complete","old",100)),202);
                Require(both.Active.Count==1&&both.Completed.Count==0,"An implicitly read old completion cannot displace newer working content");
                both=new FishTaskLedger(continuedPath);both.Update(Json(Item(0,"working","new",200)),201);
                both.Update(Json(Item(0,"complete","unseen-older",150)),202);
                Require(both.Active.Count==1&&both.Completed.Count==0,"Persisted newer work prevents stale completed turns from replacing resumed work after restart");
                both.Update(Json(Item(0,"complete","new",220)),221);
                Require(both.Completed.Count==1&&both.Completed[0].turn_id=="new"&&!both.Acknowledge(oldToken),"One latest completion and stale acknowledgement cannot remove it");
                both.Update(Json(Item(0,"complete","latest",300)),301);
                Require(both.Completed.Count==1&&both.Completed[0].turn_id=="latest","A newer completed turn replaces a previous completed turn even when its start was missed");
                var older=Item(0,"complete","legacy-old",100);older.chat_id=IDs[0];older.session_id=Guid.NewGuid().ToString();older.completion_key=IDs[0]+"\nlegacy-old";older.retained=true;older.expires_at=0;
                var newer=Item(0,"complete","legacy-new",200);newer.chat_id=IDs[0];newer.session_id=Guid.NewGuid().ToString();newer.completion_key=IDs[0]+"\nlegacy-new";newer.retained=true;newer.expires_at=0;
                string migrationPath=Path.Combine(DirectoryPath,"legacy-"+Guid.NewGuid().ToString("N")+".json");
                File.WriteAllText(migrationPath,JsonUtility.ToJson(new LegacyArchive {completed=new[]{older,newer}}));
                var migrated=new FishTaskLedger(migrationPath);
                Require(migrated.Completed.Count==1&&migrated.Completed[0].turn_id=="legacy-new","Existing per-turn archive migrates to one latest card/bowl per chat");
                migrated.Update(Json(Item(0,"working","resumed",300)),301);migrated.Update(Json(),4000);
                Require(new FishTaskLedger(migrationPath).Completed.Count==0,"Implicitly read legacy results stay replaced across restart and empty source snapshots");
            }} finally {UnityEngine.Object.DestroyImmediate(parent);}
            Debug.Log("PASS: one record per chat/continue implicitly reads/working cooker replaces rice bowl/latest-only archive migration/persisted stale-event watermark; retained expiry/restart/acknowledgement/actual bowl collider/mesh release");
        }

        public static void Render()
        {
            Run();FishCookerTaskValidation.Run();
            Directory.CreateDirectory(DirectoryPath);
            EditorSceneManager.OpenScene("Assets/Scenes/DesktopFish.unity");
            var companion=UnityEngine.Object.FindObjectOfType<FishCompanion>();var camera=companion.view;
            var motion=new FishMotion(companion.model){randomActions=false};
            float size=camera.orthographicSize;Vector3 position=camera.transform.position;
            var ledger=new FishTaskLedger();ledger.Update(Json(Item(0),Item(1),Item(2)),101);
            using(var station=new FishWorkStation(companion.model,companion.workPropShader,269,0)) {
                for(int frame=0;frame<=240;frame++){
                    float time=frame/60f;motion.Tick(time,1/60f,0,0,"working",false);
                    station.Tick(time,motion.WorkWeight,3,true);station.BindTasks(ledger.Active);
                }
                FishWorkStation.FrameWorkingCamera(camera,size,position,1);Capture(camera,"01-three-working.png");
                ledger.Update(Json(Item(0),Item(1,"complete",stamp:102),Item(2)),103);
                station.SyncCompletedTasks(ledger.Completed,4);motion.Play(FishMotion.Gesture.Cheer,4);
                for(int frame=241;frame<=480;frame++){
                    float time=frame/60f;motion.Tick(time,1/60f,0,0,"working",false);
                    station.Tick(time,motion.WorkWeight,2,true);station.BindTasks(ledger.Active);
                    FishWorkStation.FrameWorkingCamera(camera,size,position,motion.WorkWeight);
                    if(frame==264)Capture(camera,"02-bowl-pop.png");
                }
                Capture(camera,"03-two-working-retained-bowl.png");
                station.Tick(100,0,0);motion.Tick(100,1,0,0,"idle",false);Capture(camera,"04-idle-retained-bowl.png");
                ledger.Acknowledge(ledger.Completed[0].session_id);station.SyncCompletedTasks(ledger.Completed,101);station.Tick(101,1,2,true);
                motion.Tick(101,1,0,0,"working",false);Capture(camera,"05-after-acknowledgement.png");
            }
            motion.Dispose();Debug.Log("PASS: completion visual fixtures rendered");
        }
        static void Capture(Camera camera,string name)
        {
            var target=new RenderTexture(720,960,24,RenderTextureFormat.ARGB32){antiAliasing=4};var image=new Texture2D(720,960,TextureFormat.RGBA32,false);
            var old=RenderTexture.active;var background=camera.backgroundColor;
            try {camera.backgroundColor=new Color(1,.99f,.97f,1);camera.targetTexture=target;camera.Render();RenderTexture.active=target;
                image.ReadPixels(new Rect(0,0,720,960),0,0);image.Apply();File.WriteAllBytes(Path.Combine(DirectoryPath,name),image.EncodeToPNG());}
            finally {camera.targetTexture=null;camera.backgroundColor=background;RenderTexture.active=old;UnityEngine.Object.DestroyImmediate(target);UnityEngine.Object.DestroyImmediate(image);}
        }

        public static void RenderPile()
        {
            Directory.CreateDirectory(DirectoryPath);
            foreach(int count in new[]{3,8,16,32}) {
                EditorSceneManager.OpenScene("Assets/Scenes/DesktopFish.unity");
                var companion=UnityEngine.Object.FindObjectOfType<FishCompanion>();var camera=companion.view;
                float size=camera.orthographicSize;Vector3 position=camera.transform.position;
                using(var station=new FishWorkStation(companion.model,companion.workPropShader,275,0))
                using(var motion=new FishMotion(companion.model){randomActions=false}) {
                    for(int frame=0;frame<=90;frame++)motion.Tick(frame/60f,1/60f,0,0,"working",false);
                    station.Tick(1.5f,1,count,true);FishWorkStation.FrameWorkingCamera(camera,size,position,1);
                    Capture(camera,"pile-"+count+"-working.png");
                    if(count==16) {
                        var done=Enumerable.Range(0,8).Select(i=>new FishTaskItem {session_id=Guid.NewGuid().ToString(),chat_id=Guid.NewGuid().ToString(),turn_id="done-"+i}).ToArray();
                        station.SyncCompletedTasks(done,10);station.Tick(10,1,8,true);
                        Capture(camera,"pile-8-working-8-bowls.png");
                        station.Tick(11,0,0);Capture(camera,"pile-8-bowls-idle.png");
                    }
                }
            }
            Debug.Log("PASS: pile full-size visual fixtures rendered");
        }

        public static void ValidatePile()
        {
            Run();FishCookerTaskValidation.Run();
            var parent=new GameObject("Full-size pile fixture");var model=new GameObject("Model").transform;model.SetParent(parent.transform,false);
            try {using(var station=new FishWorkStation(model,Shader.Find("DesktopFish/WorkProps"),275,0)) {
                station.Tick(10,1,1,true);
                var shell=station.CookerHitAreaAt(0).GetComponentsInChildren<MeshRenderer>().First(render=>render.name!="Steam");
                Vector3 original=shell.bounds.size;Collider first=station.CookerHitAreaAt(0);
                var completed=new[]{new FishTaskItem {session_id=Guid.NewGuid().ToString(),chat_id=Guid.NewGuid().ToString(),turn_id="rice"}};
                station.SyncCompletedTasks(completed,10);station.Tick(10,1,1,true);Physics.SyncTransforms();
                var bowl=station.CompletedTaskHitAreaAt(0).GetComponent<MeshRenderer>();Vector3 bowlSize=bowl.bounds.size;
                foreach(int count in new[]{3,4,6,8,16,32,64}) {
                    station.Tick(10,1,count,true);Physics.SyncTransforms();
                    Require(station.CookerCount==count&&station.RiceBurstCount==1,"All active cookers and retained bowl stay represented");
                    Require(station.CookerHitAreaAt(0)==first&&Vector3.Distance(shell.bounds.size,original)<1e-5f,"Adding work keeps the actual existing cooker mesh at original world size");
                    Require(Vector3.Distance(bowl.bounds.size,bowlSize)<1e-5f,"Adding work keeps the actual rice bowl mesh at original world size");
                    FishPileLayoutValidation.AssertArrangement(station);
                }
                station.Tick(11,0,0);Require(Vector3.Distance(bowl.bounds.size,bowlSize)<1e-5f,"Idle retained bowl keeps the same size after all work ends");
                Require(station.PowerUpgradeMask==3&&station.SupplyAt(0).gameObject.activeSelf&&station.SupplyAt(1).gameObject.activeSelf,"Upgraded8/10-way boards remain for the rest of this run even when jobs end");
            }
            using(var nextRun=new FishWorkStation(model,Shader.Find("DesktopFish/WorkProps"),275)) {
                nextRun.Tick(1,1,2,true);Require(nextRun.PowerUpgradeMask==0&&nextRun.SupplyCapacityAt(0)==4&&nextRun.SupplyCapacityAt(1)==5,"A fresh run starts4/5-way rather than restoring previous upgrades");
            }} finally {UnityEngine.Object.DestroyImmediate(parent);}
            Debug.Log("PASS: fixed actual cooker/bowl world sizes at1/3/4/6/8/16/32/64 tasks; live object identity; bounded overlapping pile; idle bowl size preserved");
        }

        public static void BuildApplication()
        {
            FishRebuiltModel.Build();
        }
    }
}
