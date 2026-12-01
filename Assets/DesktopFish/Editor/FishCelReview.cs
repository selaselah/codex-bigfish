using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using Object = UnityEngine.Object;

namespace DesktopFish.Editor
{
    public static class FishCelReview
    {
        const string Output = "work/cel-character-review";

        static void Require(bool condition, string what)
        {
            if (!condition) throw new InvalidOperationException(what);
        }

        static void ValidateRig()
        {
            var source = AssetDatabase.LoadAssetAtPath<GameObject>(FishLowPoly5K.Folder + "/BigFish.prefab");
            var after = AssetDatabase.LoadAssetAtPath<GameObject>(FishCelModel.PrefabPath);
            var skins = after.GetComponentsInChildren<SkinnedMeshRenderer>();
            Require(skins.Sum(s => s.sharedMesh.triangles.Length / 3) == 4999, "Triangle budget");
            foreach (var s in skins)
            {
                var a = source.GetComponentsInChildren<SkinnedMeshRenderer>().Single(r => r.name == s.name);
                var x = a.sharedMesh;
                var y = s.sharedMesh;
                Require(x != y && x.name == y.name && x.vertices.SequenceEqual(y.vertices) && x.triangles.SequenceEqual(y.triangles)
                    && x.bindposes.SequenceEqual(y.bindposes) && x.boneWeights.SequenceEqual(y.boneWeights)
                    && x.uv.SequenceEqual(y.uv) && x.blendShapeCount == y.blendShapeCount
                    && a.bones.Select(b => b.name).SequenceEqual(s.bones.Select(b => b.name)), s.name + " skinning");
                var original = new Vector3[x.vertexCount];
                var copy = new Vector3[x.vertexCount];
                for (int i = 0; i < x.blendShapeCount; ++i)
                {
                    Require(x.GetBlendShapeName(i) == y.GetBlendShapeName(i)
                        && x.GetBlendShapeFrameCount(i) == y.GetBlendShapeFrameCount(i), "Expression channels");
                    for (int frame = 0; frame < x.GetBlendShapeFrameCount(i); ++frame)
                    {
                        x.GetBlendShapeFrameVertices(i, frame, original, null, null);
                        y.GetBlendShapeFrameVertices(i, frame, copy, null, null);
                        Require(original.SequenceEqual(copy), x.GetBlendShapeName(i));
                    }
                }
                Require(s.sharedMaterial.shader.name == "DesktopFish/Cel Illustration"
                    && s.sharedMaterial.passCount == 1 && !ShaderUtil.ShaderHasError(s.sharedMaterial.shader), "Cel surface");
                var plate = new List<Vector4>();
                y.GetUVs(1, plate);
                if (y.name == "RearHairCards") Require(plate.All(p => p.z == 2), "Rear hair backing material region");
                Require(plate.Count == y.vertexCount && (y.name != "Body"
                    || (plate.Any(p => p.z == -1) && plate.Any(p => p.z == -2 && p.x < .68f)
                        && plate.Any(p => p.z == -2 && p.x > .70f)
                        && plate.Any(p => p.w > 0) && plate.Where(p => p.w > 0).All(p => p.x > .56f))),
                    "Saved mesh must use the skirt, headband, collar and cheek plates");
                Debug.Log(s.name + ": " + y.triangles.Length / 3 + " triangles, " + s.bones.Length
                    + " bones, " + y.blendShapeCount + " expressions, character passes "
                    + a.sharedMaterial.passCount + " -> " + s.sharedMaterial.passCount);
            }
        }

        [MenuItem("Desktop Fish/Cel Illustration/Compare with original")]
        public static void Compare()
        {
            if (!Application.isBatchMode && !EditorSceneManager.SaveCurrentModifiedScenesIfUserWantsTo()) return;
            ValidateRig();
            bool record = Environment.GetCommandLineArgs().Contains("-cofishRecordLook");
            Render(true, record);
            Render(false, record);
        }

        static void Render(bool original, bool record)
        {
            EditorSceneManager.OpenScene(FishCelModel.ScenePath);
            var c = Object.FindObjectOfType<FishCompanion>();
            if (original)
                FishCelModel.SetModel(c, AssetDatabase.LoadAssetAtPath<GameObject>(FishLowPoly5K.Folder + "/BigFish.prefab"));
            var cam = c.view;
            var initialColor = cam.backgroundColor;
            var initialRotation = cam.transform.rotation;
            var initialPosition = cam.transform.position;
            float initialSize = cam.orthographicSize;
            var skins = c.model.GetComponentsInChildren<SkinnedMeshRenderer>();
            const int width = 468, height = 624;
            var rt = RenderTexture.GetTemporary(width, height, 24, RenderTextureFormat.ARGB32, RenderTextureReadWrite.Default, 4);
            var image = new Texture2D(width, height, TextureFormat.RGBA32, false);
            string dir = Path.Combine(Output, original ? "original" : "illustrated");
            Directory.CreateDirectory(dir);
            var meshes = new Mesh[skins.Length];
            var copies = new GameObject[skins.Length];
            var previous = RenderTexture.active;
            void Capture(string name)
            {
                cam.Render();
                RenderTexture.active = rt;
                image.ReadPixels(new Rect(0, 0, width, height), 0, 0);
                image.Apply(false);
                File.WriteAllBytes(Path.Combine(dir, name + ".png"), image.EncodeToPNG());
            }
            try
            {
                cam.aspect = (float)width / height;
                cam.targetTexture = rt;
                cam.backgroundColor = new Color32(249, 248, 246, 255);
                for (int i = 0; i < skins.Length; ++i)
                {
                    copies[i] = new GameObject("Review pose");
                    copies[i].transform.SetParent(skins[i].transform, false);
                    meshes[i] = new Mesh();
                    copies[i].AddComponent<MeshFilter>().sharedMesh = meshes[i];
                    copies[i].AddComponent<MeshRenderer>().sharedMaterial = skins[i].sharedMaterial;
                    skins[i].enabled = false;
                }
                using (var motion = new FishMotion(c.model) { randomActions = false })
                using (var station = new FishWorkStation(c.model, c.workPropShader, 377, 0))
                {
                    for (int frame = 0; frame < 160; ++frame)
                    {
                        float time = frame / 30f;
                        bool working = frame >= 25 && frame < 127;
                        if (frame == 127) motion.Play(FishMotion.Gesture.Cheer, time);
                        motion.Tick(time, 1 / 30f, 0, 0, working ? "working" : "idle", false);
                        FishBuild.ApplyMotionExpressions(c, motion);
                        station.Tick(time, motion.WorkWeight, working ? 2 : 0);
                        FishWorkStation.FrameWorkingCamera(cam, initialSize, initialPosition, motion.WorkWeight);
                        for (int i = 0; i < skins.Length; ++i) skins[i].BakeMesh(meshes[i]);
                        if (frame == 16 || frame == 77 || frame == 142)
                            Capture(frame == 16 ? "idle" : frame == 77 ? "crank" : "cheer");
                        if (record) Capture(frame.ToString("D3"));
                        if (frame == 16)
                        {
                            Vector3 front = cam.transform.position;
                            float size = cam.orthographicSize;
                            cam.backgroundColor = Color.clear;
                            Capture("alpha");
                            Require(image.GetPixel(0, 0).a < .01f, "Transparent desktop corner");
                            cam.backgroundColor = new Color32(249, 248, 246, 255);
                            Vector3 center = new Vector3(0, .77f, 0);
                            cam.orthographicSize = .42f;
                            cam.transform.position = center + Quaternion.Euler(-3, 15, 0) * Vector3.forward * 3;
                            cam.transform.LookAt(center);
                            Capture("face");
                            cam.orthographicSize = .64f;
                            center = new Vector3(0, .55f, 0);
                            cam.transform.position = center + Quaternion.Euler(-4, 165, 0) * Vector3.forward * 3;
                            cam.transform.LookAt(center);
                            Capture("back");
                            cam.transform.SetPositionAndRotation(front, initialRotation);
                            cam.orthographicSize = size;
                        }
                    }
                    Require(motion.HairSimulation != null && motion.HairSimulation.Active
                        && motion.HairSimulation.SafetyResets == 0, "Hair simulation lost its registered mesh");
                }
            }
            finally
            {
                for (int i = 0; i < skins.Length; ++i)
                {
                    skins[i].enabled = true;
                    Object.DestroyImmediate(copies[i]);
                    Object.DestroyImmediate(meshes[i]);
                }
                cam.targetTexture = null;
                cam.backgroundColor = initialColor;
                cam.transform.SetPositionAndRotation(initialPosition, initialRotation);
                cam.orthographicSize = initialSize;
                RenderTexture.active = previous;
                RenderTexture.ReleaseTemporary(rt);
                Object.DestroyImmediate(image);
                EditorSceneManager.OpenScene(FishCelModel.ScenePath); // Discard the review pose.
            }
        }
    }
}
