using System;
using System.IO;
using UnityEngine;

namespace DesktopFish.Editor
{
    public static class FishCodexReadValidation
    {
        [Serializable] sealed class Snapshot { public FishTaskItem[] tasks; public FishTaskReadReceipt[] read_completions; }
        static readonly string[] IDs={"00000000-0000-4000-8000-000000000301","00000000-0000-4000-8000-000000000302","00000000-0000-4000-8000-000000000303"};
        static void Require(bool value,string reason) { if(!value)throw new InvalidOperationException(reason); }
        static FishTaskItem Item(int i,string state="complete",string turn="turn1",double at=100)
            =>new FishTaskItem {session_id=IDs[i],state=state,turn_id=turn,updated_at=at,expires_at=at+3600,title="Read receipt fixture",summary="Fixture"};
        static FishTaskReadReceipt Read(int i,string turn="turn1")=>new FishTaskReadReceipt {session_id=IDs[i],turn_id=turn};
        static string Json(FishTaskItem[] tasks,params FishTaskReadReceipt[] reads)=>JsonUtility.ToJson(new Snapshot {tasks=tasks,read_completions=reads});
        public static void Run()
        {
            const string directory="work/codex-read-sync-303";Directory.CreateDirectory(directory);
            string path=Path.GetFullPath(Path.Combine(directory,"ledger-"+Guid.NewGuid().ToString("N")+".json"));
            var ledger=new FishTaskLedger(path);var source=new[]{Item(0),Item(1),Item(2,"working")};
            ledger.Update(Json(source),101);Require(ledger.Completed.Count==2&&ledger.Active.Count==1,"Fixture includes read/unread bowls and working cooker");
            string unread=ledger.Completed[0].chat_id==IDs[1]?ledger.Completed[0].session_id:ledger.Completed[1].session_id;
            var parent=new GameObject("Codex read fixture");var model=new GameObject("Model").transform;model.SetParent(parent.transform,false);
            try {using(var station=new FishWorkStation(model,Shader.Find("DesktopFish/WorkProps"),303,0)) {
                station.Tick(1,1,1,true);station.BindTasks(ledger.Active);station.SyncCompletedTasks(ledger.Completed,1);station.Tick(100,1,1,true);
                Require(station.RiceBurstCount==2&&station.CookerCount==1,"Actual props initially show both bowls");
                ledger.Update(Json(source,Read(0)),102);station.SyncCompletedTasks(ledger.Completed,101);station.Tick(101,1,1,true);station.BindTasks(ledger.Active);
                Require(ledger.Completed.Count==1&&ledger.Completed[0].session_id==unread&&ledger.Active.Count==1,"Exact external read removes only its green card, preserving unread chat and active work");
                Require(station.RiceBurstCount==1&&station.CompletedTaskIdAt(0)==unread&&station.CookerCount==1,"External read removes matching actual bowl, preserving remaining props");
                ledger=new FishTaskLedger(path);ledger.Update(Json(source),103);
                Require(ledger.Completed.Count==1&&ledger.Completed[0].session_id==unread,"Read tombstone survives restart and stale completion with no receipt");
                ledger.Update(Json(Array.Empty<FishTaskItem>()),4000);
                Require(ledger.Completed.Count==1,"Missing snapshot rows do not imply reading after source TTL");
                ledger.Update(Json(Array.Empty<FishTaskItem>(),Read(1)),4001);
                Require(ledger.Completed.Count==0,"Receipt removes retained bowl/card even after lifecycle TTL");
                ledger.Update(Json(new[]{Item(0,"working","turn2",5000)},Read(0)),5001);
                Require(ledger.Active.Count==1,"Old read receipt cannot remove later active turn");
                ledger.Update(Json(new[]{Item(0,turn:"turn2",at:5010)},Read(0)),5011);
                Require(ledger.Completed.Count==1&&ledger.Completed[0].turn_id=="turn2","Old read receipt cannot remove later completed turn");
                ledger.Update(Json(Array.Empty<FishTaskItem>(),null,new FishTaskReadReceipt {session_id="bad",turn_id="turn2"},Read(1,"turn2")),5012);
                Require(ledger.Completed.Count==1,"Malformed and different-chat receipts preserve completion");
                ledger.Update(Json(new[]{Item(0,turn:"turn2",at:5010)},Read(0,"turn2")),5013);
                Require(ledger.Completed.Count==0&&new FishTaskLedger(path).Completed.Count==0,"New exact read persists and cannot be resurrected by same published source");
                var initial=new FishTaskLedger();initial.Update(Json(new[]{Item(0)},Read(0)),101);
                Require(initial.Completed.Count==0,"Already-read turn is suppressed on first observation before any bowl appears");
            }} finally {UnityEngine.Object.DestroyImmediate(parent);}
            FishCompletionValidation.Run();
            Debug.Log("PASS: Codex exact-turn read receipts remove linked green cards/actual bowls, retain unread/active/later turns, work after TTL/restart and reject resurrection; existing completion regressions pass");
        }
    }
}
