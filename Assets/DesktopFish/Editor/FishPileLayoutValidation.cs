using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using UnityEngine;
using UnityEditor.SceneManagement;

namespace DesktopFish.Editor {
    public static class FishPileLayoutValidation {
        static readonly string Output="work/pile-gravity-281";
        static void Require(bool value,string message){if(!value)throw new InvalidOperationException(message);}
        static string ID(int i)=>"00000000-0000-4000-8000-"+(i+1).ToString("D12");
        static FishTaskItem Active(int i)=>new FishTaskItem{session_id=ID(i),chat_id=ID(i),turn_id="work",state="working"};
        static FishTaskItem Done(int i)=>new FishTaskItem{session_id="10000000-0000-4000-8000-"+(i+1).ToString("D12"),chat_id=ID(i),turn_id="work",state="complete",retained=true};
        static Transform PotRoot(FishWorkStation station,int index)=>station.CookerHitAreaAt(index).transform.parent;
        static Dictionary<string,Vector3> Locations(FishWorkStation station){var result=new Dictionary<string,Vector3>();for(int i=0;i<station.CookerCount;i++)if(station.CookerTaskIdAt(i)!=null)result[station.CookerTaskIdAt(i)]=PotRoot(station,i).localPosition;return result;}
        public static void Run(){
            Directory.CreateDirectory(Output);
            ValidateRemoval(6,4,Array.Empty<int>());
            var parent=new GameObject("Stable pile fixture");var model=new GameObject("Model").transform;model.SetParent(parent.transform,false);
            try{using(var station=new FishWorkStation(model,Shader.Find("DesktopFish/WorkProps"),279,0)){
                var active=Enumerable.Range(0,9).Select(Active).ToList();
                station.Tick(1,1,9,true);station.BindTasks(active);var original=Locations(station);
                var completed=new List<FishTaskItem>{Done(1)};active.RemoveAll(x=>x.session_id==ID(1));
                station.SyncCompletedTasks(completed,2);station.Tick(2,1,8,true);station.BindTasks(active);
                Require(Vector3.Distance(station.RiceBurstAt(0).localPosition,original[ID(1)])<1e-5f,"Completed bowl must inherit its own cooker's anchor without moving to the end of the active list");
                for(int frame=0;frame<=120;frame++){
                    station.Tick(2+frame/30f,1,8,true);
                    Require(Vector3.Distance(station.RiceBurstAt(0).localPosition,original[ID(1)])<1e-5f,"Bowl root stays fixed throughout the lid/pop/landing animation");
                }
                var hit=station.CompletedTaskHitAreaAt(0);
                Require(Vector3.Distance(hit.transform.localPosition,Vector3.zero)<1e-5f,"Settled bowl has no sideways/depth/ground-floor offset from the inherited cooker anchor");
                foreach(var pair in Locations(station))Require(Vector3.Distance(pair.Value,original[pair.Key])<1e-5f,"A completion must not move any surviving cooker");
                foreach(int i in new[]{0,3,8}){completed.Insert(0,Done(i));active.RemoveAll(x=>x.session_id==ID(i));}
                station.SyncCompletedTasks(completed,7);station.Tick(12,1,5,true);station.BindTasks(active);
                for(int i=0;i<station.RiceBurstCount;i++){
                    string token=station.CompletedTaskIdAt(i);int source=completed.FindIndex(x=>x.session_id==token);
                    Require(Vector3.Distance(station.RiceBurstAt(i).localPosition,original[completed[source].chat_id])<1e-5f,"Simultaneous completions/reordered notice tokens keep their own physical locations");
                }
                AssertArrangement(station);
                for(int i=9;i<18;i++)active.Add(Active(i));
                station.Tick(13,1,14,true);station.BindTasks(active);AssertArrangement(station);
                Physics.SyncTransforms();int front=Enumerable.Range(0,station.CookerCount).First(i=>station.CookerTaskIdAt(i)==ID(9));
                var box=(BoxCollider)station.CookerHitAreaAt(front);Vector3 center=box.transform.TransformPoint(box.center);
                Require(station.TryGetCookerTask(new Ray(center+Vector3.forward,Vector3.back),out string selected)&&selected==ID(9),"Overlapping heaps route a click to the nearest visible front cooker, not the hidden earlier heap");
                foreach(var pair in original){
                    int index=Enumerable.Range(0,station.CookerCount).Where(i=>station.CookerTaskIdAt(i)==pair.Key).DefaultIfEmpty(-1).First();
                    if(index>=0)Require(Vector3.Distance(PotRoot(station,index).localPosition,pair.Value)<1e-5f,"Starting a second pile does not move established first-pile cookers");
                }
            }}finally{UnityEngine.Object.DestroyImmediate(parent);}
            ValidateRemoval(1,0,Array.Empty<int>());
            ValidateRemoval(3,1,Array.Empty<int>());
            ValidateRemoval(6,1,new[]{4});
            ValidateRemoval(9,1,new[]{4,6,8});
            ValidateRemoval(9,4,new[]{6,8});
            ValidateRemoval(9,8,Array.Empty<int>());
            ValidateRemoval(18,1,new[]{4,6,8});
            ValidateRemoval(18,13,new[]{15,17});
            ValidateRemoval(9,1,new[]{4,6,8},true);
            ValidateRapidLifecycle();
            FishCompletionValidation.ValidatePile();
            Debug.Log("PASS: lazy nearest higher-row gravity, no horizontal shuffle/no cross-heap motion; top-row gaps remain; cascading accelerated drops/soft landing/no teleport; rapid reads/complete/resume mid-flight; original completion anchors/scale/ledger/collider regressions");
        }
        static Dictionary<string,Transform> Actors(FishWorkStation station){
            var result=new Dictionary<string,Transform>();
            for(int i=0;i<station.CookerCount;i++)result[station.CookerTaskIdAt(i)]=PotRoot(station,i);
            for(int i=0;i<station.RiceBurstCount;i++)result[ID(int.Parse(station.CompletedTaskIdAt(i).Substring(24))-1)]=station.RiceBurstAt(i);
            return result;
        }
        static Dictionary<string,int> Slots(FishWorkStation station){
            var result=new Dictionary<string,int>();
            for(int i=0;i<station.CookerCount;i++)result[station.CookerTaskIdAt(i)]=station.CookerSlotAt(i);
            for(int i=0;i<station.RiceBurstCount;i++)result[ID(int.Parse(station.CompletedTaskIdAt(i).Substring(24))-1)]=station.CompletedSlotAt(i);
            return result;
        }
        static void RequireSlots(FishWorkStation station,Dictionary<string,int> expected){
            var actual=Slots(station);Require(actual.Count==expected.Count&&actual.All(x=>expected.TryGetValue(x.Key,out int slot)&&slot==x.Value),"Only the explicitly nearest higher-row donors change slots; all other actors keep their positions");
        }
        static void ValidateRemoval(int count,int removed,int[] donors,bool allCompleted=false){
            var parent=new GameObject("Lazy gravity fixture");var model=new GameObject("Model").transform;model.SetParent(parent.transform,false);
            try{using(var station=new FishWorkStation(model,Shader.Find("DesktopFish/WorkProps"),281,0)){
                var active=Enumerable.Range(0,count).Select(Active).ToList();station.Tick(1,1,count,true);station.BindTasks(active);
                var coordinates=Actors(station).ToDictionary(x=>Slots(station)[x.Key],x=>x.Value.localPosition);
                var completed=(allCompleted?Enumerable.Range(0,count):new[]{removed}).Select(Done).ToList();
                active.RemoveAll(x=>completed.Any(done=>done.chat_id==x.session_id));station.SyncCompletedTasks(completed,2);station.Tick(7,1,active.Count,true);station.BindTasks(active);
                var original=Actors(station);var before=original.ToDictionary(x=>x.Key,x=>x.Value.localPosition);var expected=Slots(station);expected.Remove(ID(removed));
                int target=removed;foreach(int donor in donors){expected[ID(donor)]=target;target=donor;}
                completed.RemoveAll(x=>x.chat_id==ID(removed));station.SyncCompletedTasks(completed,8);station.Tick(8,1,active.Count,true);station.BindTasks(active);RequireSlots(station,expected);
                foreach(var actor in Actors(station)){
                    Require(actor.Value==original[actor.Key],"Reflow keeps the existing cooker/bowl transform and collider identity");
                    Require(Vector3.Distance(actor.Value.localPosition,before[actor.Key])<1e-5f,"Slot assignment must start at the current pose instead of teleporting on click");
                }
                var moving=new HashSet<string>(donors.Select(ID));
                station.Tick(8.09f,1,active.Count,true);station.BindTasks(active);
                if(donors.Length>0){var falling=Actors(station)[ID(donors[0])];Require(falling.localPosition.y<before[ID(donors[0])].y-1e-5f&&falling.localPosition.y>coordinates[removed].y,"Nearest donor is visibly between its old and lower anchor during the accelerated fall");}
                for(int frame=6;frame<=60;frame++){
                    station.Tick(8+frame/60f,1,active.Count,true);station.BindTasks(active);
                    foreach(var actor in Actors(station))if(!moving.Contains(actor.Key))Require(Vector3.Distance(actor.Value.localPosition,before[actor.Key])<1e-5f,"Unrelated same-row actors and other heaps must stay exactly still throughout the drop");
                }
                foreach(var actor in Actors(station))Require(Vector3.Distance(actor.Value.localPosition,coordinates[expected[actor.Key]])<1e-5f,"Animated donors settle exactly at the chosen lower slots");
                AssertArrangement(station);active.Reverse();station.BindTasks(active);RequireSlots(station,expected);
                // The final vacancy stays where the last donor was. A new task
                // can fill it, without another global reordering of survivors.
                active.Add(Active(count));station.Tick(10,1,active.Count,true);station.BindTasks(active);
                Require(Slots(station)[ID(count)]==target,"New work reuses the remaining local vacancy");
                foreach(var pair in expected)Require(Slots(station)[pair.Key]==pair.Value,"New work does not reshuffle existing actors");
                AssertArrangement(station);
            }}finally{UnityEngine.Object.DestroyImmediate(parent);}
        }
        static void ValidateRapidLifecycle(){
            var parent=new GameObject("Rapid drop lifecycle fixture");var model=new GameObject("Model").transform;model.SetParent(parent.transform,false);
            try{using(var station=new FishWorkStation(model,Shader.Find("DesktopFish/WorkProps"),281,0)){
                var active=Enumerable.Range(0,9).Select(Active).ToList();station.Tick(1,1,9,true);station.BindTasks(active);
                var completed=new List<FishTaskItem>{Done(0),Done(1)};active.RemoveAll(x=>x.session_id==ID(0)||x.session_id==ID(1));
                station.SyncCompletedTasks(completed,2);station.Tick(7,1,7,true);station.BindTasks(active);
                completed.RemoveAt(0);station.SyncCompletedTasks(completed,8);station.Tick(8,1,7,true);station.BindTasks(active);
                station.Tick(8.10f,1,7,true);station.BindTasks(active);var mid=Actors(station).ToDictionary(x=>x.Key,x=>x.Value.localPosition);
                completed.Clear();station.SyncCompletedTasks(completed,8.10f);station.BindTasks(active);
                foreach(var actor in Actors(station))Require(Vector3.Distance(actor.Value.localPosition,mid[actor.Key])<1e-5f,"A second read during a drop retargets from current poses without snapping");
                station.Tick(8.18f,1,7,true);station.BindTasks(active);
                Vector3 current=Actors(station)[ID(4)].localPosition;
                completed.Add(Done(4));active.RemoveAll(x=>x.session_id==ID(4));station.SyncCompletedTasks(completed,8.18f);station.Tick(8.18f,1,6,true);station.BindTasks(active);
                Require(Vector3.Distance(Actors(station)[ID(4)].localPosition,current)<1e-5f,"A cooker completing mid-drop transfers the exact moving pose to its rice bowl");
                station.Tick(8.21f,1,6,true);station.BindTasks(active);current=Actors(station)[ID(4)].localPosition;
                completed.Clear();active.Add(Active(4));station.SyncCompletedTasks(completed,8.21f);station.Tick(8.21f,1,7,true);station.BindTasks(active);
                Require(Vector3.Distance(Actors(station)[ID(4)].localPosition,current)<1e-5f,"Continuing a chat mid-drop hands current pose and drop inertia back to the cooker");
                station.Tick(10,1,7,true);station.BindTasks(active);AssertArrangement(station);
                Require(Slots(station).Values.Distinct().Count()==7,"Rapid lifecycle never assigns two actors to the same target");
            }}finally{UnityEngine.Object.DestroyImmediate(parent);}
        }
        public static void AssertArrangement(FishWorkStation station){
            // Independent explicit layout contract; inspect the final transforms,
            // shared by active cookers and retained bowls, rather than a helper's return value.
            var roots=Enumerable.Range(0,station.CookerCount).Select(i=>new KeyValuePair<int,Transform>(station.CookerSlotAt(i),PotRoot(station,i))).Concat(Enumerable.Range(0,station.RiceBurstCount).Select(i=>new KeyValuePair<int,Transform>(station.CompletedSlotAt(i),station.RiceBurstAt(i)))).ToArray();
            float[] x={-.07125f,.20f,.47125f,-.07125f,.20f,.47125f,.064375f,.335625f,.20f};
            float[] y={.085f,.085f,.085f,.255f,.255f,.255f,.425f,.425f,.595f};
            var occupied=new HashSet<int>();
            var depths=new SortedDictionary<int,float>();
            foreach(var actor in roots){var root=actor.Value;
                Require(Vector3.Distance(root.localScale,Vector3.one*1.75f)<1e-5f,"Every cooker and bowl retains full size");
                int pile=actor.Key/9,place=actor.Key%9;
                Require(actor.Key>=0&&occupied.Add(actor.Key),"Every cooker/bowl owns one unique shared physical slot");
                Require(Mathf.Abs(root.localPosition.x-x[place])<1e-5f&&Mathf.Abs(root.localPosition.y-y[place])<1e-5f,"Rows are aligned3/3/2/1 with exactly shared lower columns and centered upper rows");
                if(depths.TryGetValue(pile,out float depth))Require(Mathf.Abs(root.localPosition.z-depth)<1e-5f,"All rows of one heap share a depth plane");else depths[pile]=root.localPosition.z;
            }
            float prior=float.NegativeInfinity;foreach(var pair in depths){Require(pair.Value>prior&&pair.Value>=.430f&&pair.Value<1.630f,"New heaps advance toward the camera with bounded depth, never behind the previous heap");prior=pair.Value;if(pair.Key==0)Require(Mathf.Abs(pair.Value-.430f)<1e-5f,"Original heap keeps its fixed front plane");if(pair.Key==1)Require(Mathf.Abs(pair.Value-.670f)<1e-5f,"Second heap starts in front of the first");}
        }
        public static void Render(){
            Run();
            foreach(int count in new[]{9,6}){
                EditorSceneManager.OpenScene("Assets/Scenes/DesktopFish.unity");var companion=UnityEngine.Object.FindObjectOfType<FishCompanion>();var camera=companion.view;
                float size=camera.orthographicSize;Vector3 position=camera.transform.position;
                using(var station=new FishWorkStation(companion.model,companion.workPropShader,279,0))using(var motion=new FishMotion(companion.model){randomActions=false}){
                    var tasks=Enumerable.Range(0,count).Select(Active).ToList();
                    for(int frame=0;frame<=120;frame++){float t=frame/60f;motion.Tick(t,1/60f,0,0,"working",false);station.Tick(t,motion.WorkWeight,count,true);station.BindTasks(tasks);}
                    FishBuild.ApplyMotionExpressions(companion,motion);FishWorkStation.FrameWorkingCamera(camera,size,position,1);
                    int read=count==9?1:4;var completed=new List<FishTaskItem>{Done(read)};tasks.RemoveAll(x=>x.session_id==ID(read));
                    station.SyncCompletedTasks(completed,2);station.Tick(7,1,tasks.Count,true);station.BindTasks(tasks);Capture(camera,"pile-"+count+"-before-read.png");
                    var skins=companion.model.GetComponentsInChildren<SkinnedMeshRenderer>();foreach(var skin in skins)skin.enabled=false;
                    string frames=Output+"/frames-"+count;Directory.CreateDirectory(frames);
                    for(int frame=0;frame<72;frame++){
                        float t=7+frame/24f;if(frame==12){completed.Clear();station.SyncCompletedTasks(completed,t);}
                        station.Tick(t,1,tasks.Count,true);station.BindTasks(tasks);Capture(camera,"frames-"+count+"/"+frame.ToString("D4")+".png",480,640);
                        if(frame==15||frame==20)Capture(camera,"pile-"+count+"-drop-"+frame+".png");
                    }
                    Capture(camera,"pile-"+count+"-after-read-isolated.png");foreach(var skin in skins)skin.enabled=true;Capture(camera,"pile-"+count+"-after-read.png");
                }
            }
            Debug.Log("PASS: both fixed-camera lower-row cascade and upper-row non-movement sequences rendered,72frames each");
        }
        static void Capture(Camera camera,string name,int width=720,int height=960){
            var target=new RenderTexture(width,height,24,RenderTextureFormat.ARGB32){antiAliasing=4};var image=new Texture2D(width,height,TextureFormat.RGBA32,false);var previous=RenderTexture.active;var background=camera.backgroundColor;
            try{camera.targetTexture=target;camera.backgroundColor=new Color(1,.995f,.98f,1);camera.Render();RenderTexture.active=target;image.ReadPixels(new Rect(0,0,width,height),0,0);image.Apply();File.WriteAllBytes(Output+"/"+name,image.EncodeToPNG());}
            finally{camera.targetTexture=null;camera.backgroundColor=background;RenderTexture.active=previous;UnityEngine.Object.DestroyImmediate(target);UnityEngine.Object.DestroyImmediate(image);}
        }
    }
}
