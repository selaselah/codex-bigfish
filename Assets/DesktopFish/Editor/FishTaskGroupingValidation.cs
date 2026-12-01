using System;
using System.IO;
using System.Linq;
using System.Text;
using UnityEngine;

namespace DesktopFish.Editor
{
    public static class FishTaskGroupingValidation
    {
        [Serializable] sealed class Snapshot {public FishTaskItem[] tasks,contexts;public FishTaskHost[] hosts;public FishTaskReadReceipt[] read_completions;}
        const string Local="00000000-0000-4000-8000-000000000501",Remote="00000000-0000-4000-8000-000000000502";
        static readonly FishTaskHost[] Hosts={new FishTaskHost {host_id="local",host_name="本机",status="connected"},new FishTaskHost {host_id="ssh:fixture",host_name="开发机",status="connected"}};
        static FishTaskItem Item(bool remote,string state="working",string turn="one",double at=100)=>new FishTaskItem {
            session_id=remote?Remote:Local,source_chat_id=Local,host_id=remote?"ssh:fixture":"local",host_name=remote?"开发机":"本机",
            project_id="same-project-id",project_name="CoFish",title="Task",summary="Public progress",state=state,turn_id=turn,updated_at=at,expires_at=at+3600};
        static string Json(FishTaskItem[] tasks,FishTaskReadReceipt[] reads=null,FishTaskItem[] contexts=null)=>JsonUtility.ToJson(new Snapshot {tasks=tasks,hosts=Hosts,read_completions=reads,contexts=contexts});
        static void Require(bool condition,string message){if(!condition)throw new InvalidOperationException(message);}
        public static void Run()
        {
            const string directory="work/remote-projects-305";Directory.CreateDirectory(directory);
            string path=Path.GetFullPath(Path.Combine(directory,"ledger-"+Guid.NewGuid().ToString("N")+".json"));var ledger=new FishTaskLedger(path);
            ledger.Update(Json(new[]{Item(false),Item(true)}),101);
            Require(ledger.Active.Count==2&&ledger.Active.All(item=>item.source_chat_id==Local),"Same original chat UUID on local/remote remains two separate logical tasks");
            var exported=JsonUtility.FromJson<Snapshot>(ledger.Json);
            Require(exported.hosts.Length==2&&exported.tasks.Select(item=>item.host_id).Distinct().Count()==2&&exported.tasks.All(item=>item.project_name=="CoFish"),"Host and project fields survive observer-to-ledger-to-native serialization");
            ledger.Update(Json(new[]{Item(false),Item(true,"complete",at:110)}),111);string token=ledger.Completed.Single().session_id;
            ledger=new FishTaskLedger(path);Require(ledger.Completed.Single().host_id=="ssh:fixture"&&ledger.Completed.Single().source_chat_id==Local,"Retained remote completion preserves its real source identity across restart");
            ledger.Update(Json(new[]{Item(false)},new[]{new FishTaskReadReceipt {session_id=Local,turn_id="one"}}),112);
            Require(ledger.Completed.Count==1&&ledger.Active.Count==1,"Reading a same-UUID local chat cannot acknowledge a different remote result");
            var context=Item(true);context.project_name="Renamed project";
            ledger.Update(Json(new[]{Item(false)},contexts:new[]{context}),113);
            Require(ledger.Completed.Single().session_id==token&&ledger.Completed.Single().project_name=="Renamed project","Context-only grouping updates retain the exact bowl/card notification token");
            ledger.Update(Json(new[]{Item(false)},new[]{new FishTaskReadReceipt {session_id=Remote,turn_id="one"}}),114);
            Require(ledger.Completed.Count==0&&ledger.Active.Count==1,"Exact remote read removes only that environment's result");
            ledger.Update(Json(new[]{Item(false),Item(true,turn:"two",at:120)}),121);
            Require(ledger.Active.Count==2,"Remote next turn resumes independently after acknowledgement");
            var large=Enumerable.Range(0,64).Select(i=>{var item=Item(i%2==0);item.session_id=new Guid(i,0,0,new byte[8]).ToString();item.title=new string('鱼',160);item.message=new string('鱼',600);item.project_name=new string('鱼',80);return item;}).ToArray();
            ledger=new FishTaskLedger();ledger.Update(Json(large),101);
            Require(ledger.Active.Count==64&&Encoding.UTF8.GetByteCount(ledger.Json)<=256*1024,"Maximum grouped Unicode snapshot keeps all task identities within native reader budget");
            Debug.Log("PASS: host/project metadata roundtrip, same-UUID source isolation, retained remote grouping/context identity, scoped read acknowledgement, later turn and Unicode budget");
            FishCodexReadValidation.Run();
        }
    }
}
