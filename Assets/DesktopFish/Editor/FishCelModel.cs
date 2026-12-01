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
    public static class FishCelModel
    {
        public const string Folder = "Assets/DesktopFish/Cel5K";
        public const string PrefabPath = Folder + "/CoFish.prefab";
        public const string ScenePath = Folder + "/DesktopFish.unity";
        const string OriginalScene = "Assets/Scenes/DesktopFish.unity";
        const string OriginalPrefab = FishLowPoly5K.Folder + "/BigFish.prefab";

        [MenuItem("Desktop Fish/Cel Illustration/Rebuild character assets")]
        public static void Author()
        {
            if (!Application.isBatchMode && !EditorSceneManager.SaveCurrentModifiedScenesIfUserWantsTo()) return;
            string artPath = Folder + "/CharacterArt.png";
            var importer = (TextureImporter)AssetImporter.GetAtPath(artPath);
            importer.sRGBTexture = true;
            importer.mipmapEnabled = true;
            importer.filterMode = FilterMode.Trilinear;
            importer.anisoLevel = 4;
            importer.textureCompression = TextureImporterCompression.CompressedHQ;
            importer.wrapModeU = TextureWrapMode.Repeat;
            importer.wrapModeV = TextureWrapMode.Clamp;
            importer.alphaSource = TextureImporterAlphaSource.None;
            importer.maxTextureSize = 1024;
            importer.SaveAndReimport();
            var art = AssetDatabase.LoadAssetAtPath<Texture2D>(artPath);
            var shader = AssetDatabase.LoadAssetAtPath<Shader>(Folder + "/CelInk.shader");
            if (!shader || ShaderUtil.ShaderHasError(shader) || !art || art.width != 1024 || art.height != 1024)
                throw new InvalidOperationException("Invalid cel illustration or shader.");

            var scene = EditorSceneManager.NewPreviewScene();
            try
            {
                var source = AssetDatabase.LoadAssetAtPath<GameObject>(OriginalPrefab);
                var fish = (GameObject)PrefabUtility.InstantiatePrefab(source, scene);
                foreach (var skin in fish.GetComponentsInChildren<SkinnedMeshRenderer>())
                {
                    string name = skin.sharedMesh.name; // Used for the rig's calibrated hair domains.
                    var mesh = Object.Instantiate(skin.sharedMesh);
                    mesh.name = name;
                    var original = skin.sharedMaterial.mainTexture;
                    var swatches = new Texture2D(2, 2, TextureFormat.RGBA32, false);
                    try
                    {
                        if (!swatches.LoadImage(File.ReadAllBytes(AssetDatabase.GetAssetPath(original))))
                            throw new InvalidOperationException("Cannot read original pigment.");
                        PaintMesh(mesh, swatches);
                    }
                    finally { Object.DestroyImmediate(swatches); }
                    var material = new Material(shader) {name = name + " Ink", mainTexture = original};
                    material.SetTexture("_Artwork", art);
                    material.SetFloat("_ExpressionLayer", name == "Face" ? 1 : 0);
                    skin.sharedMesh = StoreMesh(mesh, Folder + "/" + name + ".asset");
                    skin.sharedMaterial = StoreMaterial(material, Folder + "/" + name + ".mat");
                    PrefabUtility.RecordPrefabInstancePropertyModifications(skin);
                }
                if (!PrefabUtility.SaveAsPrefabAsset(fish, PrefabPath))
                    throw new InvalidOperationException("Could not save the illustrated prefab.");
            }
            finally { EditorSceneManager.ClosePreviewScene(scene); }
            AssetDatabase.SaveAssets();

            if (!AssetDatabase.LoadAssetAtPath<SceneAsset>(ScenePath))
            {
                if (!AssetDatabase.CopyAsset(OriginalScene, ScenePath))
                    throw new IOException("Could not copy the desktop scene.");
                var desktop = EditorSceneManager.OpenScene(ScenePath);
                var companion = Object.FindObjectOfType<FishCompanion>();
                var prefab = AssetDatabase.LoadAssetAtPath<GameObject>(PrefabPath);
                SetModel(companion, prefab);
                if (!EditorSceneManager.SaveScene(desktop)) throw new IOException("Could not save desktop scene.");
            }
        }

        internal static void SetModel(FishCompanion companion, GameObject prefab)
        {
            var old = companion.model;
            var instance = (GameObject)PrefabUtility.InstantiatePrefab(prefab, old.gameObject.scene);
            instance.transform.SetParent(old.parent, false);
            instance.transform.localPosition = old.localPosition;
            instance.transform.localRotation = old.localRotation;
            instance.transform.localScale = old.localScale;
            companion.model = instance.transform;
            companion.face = instance.GetComponentsInChildren<SkinnedMeshRenderer>().Single(s => s.name == "Face");
            Object.DestroyImmediate(old.gameObject);
            EditorUtility.SetDirty(companion);
        }

        static Material StoreMaterial(Material asset, string path)
        {
            var existing = AssetDatabase.LoadAssetAtPath<Material>(path);
            if (!existing) { AssetDatabase.CreateAsset(asset, path); return asset; }
            EditorUtility.CopySerialized(asset, existing);
            EditorUtility.SetDirty(existing);
            Object.DestroyImmediate(asset);
            return existing;
        }

        static Mesh StoreMesh(Mesh mesh, string path)
        {
            if (!AssetDatabase.LoadAssetAtPath<Mesh>(path))
            {
                AssetDatabase.CreateAsset(mesh, path);
                return mesh;
            }
            // CopySerialized doesn't replace Unity's native vertex stream on an
            // already loaded Mesh. Import the complete serialized mesh under its stable GUID.
            // Unity takes the main object's name from the file when creating a mesh asset.
            string scratch = AssetDatabase.GUIDToAssetPath(AssetDatabase.CreateFolder(Folder, "MeshBake"));
            string temporary = scratch + "/" + Path.GetFileName(path);
            try
            {
                AssetDatabase.CreateAsset(mesh, temporary);
                File.Copy(temporary, path, true);
                AssetDatabase.ImportAsset(path, ImportAssetOptions.ForceUpdate | ImportAssetOptions.ForceSynchronousImport);
                return AssetDatabase.LoadAssetAtPath<Mesh>(path);
            }
            finally { AssetDatabase.DeleteAsset(scratch); }
        }

        // Unwrap each connected lock about its own longitude. A lock that crosses
        // the centre back may extend past U=1. Repeat sampling keeps its stroke continuous.
        static IEnumerable<IGrouping<int, int>> Islands(Mesh mesh)
        {
            var parent = Enumerable.Range(0, mesh.vertexCount).ToArray();
            int Root(int i)
            {
                while (i != parent[i]) { parent[i] = parent[parent[i]]; i = parent[i]; }
                return i;
            }
            var indices = mesh.triangles;
            for (int t = 0; t < indices.Length; t += 3)
            {
                int root = Root(indices[t]);
                parent[Root(indices[t + 1])] = root;
                parent[Root(indices[t + 2])] = root;
            }
            return Enumerable.Range(0, parent.Length).GroupBy(Root);
        }

        static bool CheekUV(Vector2 pixel)
        {
            return (pixel.x >= 648 && pixel.x <= 752 && pixel.y >= 784 && pixel.y <= 1080)
                || (pixel.x >= 512 && pixel.x <= 568 && ((pixel.y >= 1696 && pixel.y <= 1824)
                    || (pixel.y >= 1856 && pixel.y <= 1984)));
        }

        static void PaintMesh(Mesh mesh, Texture2D paint)
        {
            var vertices = mesh.vertices;
            var normals = mesh.normals;
            var colors = mesh.colors;
            var weights = mesh.boneWeights;
            var uv = mesh.uv;
            var ink = new Vector4[mesh.vertexCount];
            bool cards = mesh.name == "RearHairCards";
            bool face = mesh.name == "Face";
            bool IsHair(int i)
            {
                if (cards) return true;
                if (face) return false;
                if (FishHeadBowGuides.InChart(uv[i], -1) || FishHeadBowGuides.InChart(uv[i], 1)) return false;
                if (FishFinPaintGuides.ContainsUV(uv[i])) return false;
                int bone = weights[i].boneIndex0;
                if (bone >= 5 && bone <= 9) return true;
                if ((bone != 4 && bone != 3) || CheekUV(Vector2.Scale(uv[i], new Vector2(1024, 2048)))) return false;
                var sample = colors[i] * paint.GetPixelBilinear(uv[i].x, uv[i].y);
                return sample.b > 1.34f * sample.r && sample.b > 1.21f * sample.g;
            }
            foreach (var island in Islands(mesh))
            {
                bool hair = island.Count(IsHair) > island.Count() / 2;
                var center = island.Aggregate(Vector3.zero, (sum, i) => sum + vertices[i]) / island.Count();
                float meridian = Mathf.Atan2(center.x, center.z + .065f) * Mathf.Rad2Deg;
                // The original fringe has a root-to-tip chart per lock. Use that chart
                // for the brush direction so a highlight bends with its own fringe.
                bool fringe = hair && !cards && center.y > .65f && center.z > .035f
                    && island.All(i => uv[i].x < .75f && uv[i].y >= 128f / 2048 && uv[i].y <= 1088f / 2048);
                Vector2 chart = Vector2.Scale(uv[island.First()], new Vector2(1024, 2048));
                float chartY = 144 + 320 * Mathf.Floor((chart.y - 128) / 320);
                foreach (int i in island)
                {
                    Vector3 p = vertices[i];
                    Vector2 pixel = Vector2.Scale(uv[i], new Vector2(1024, 2048));
                    if (hair)
                    {
                        float angle = Mathf.Atan2(p.x, p.z + .065f) * Mathf.Rad2Deg;
                        float u = .5f + (meridian + Mathf.DeltaAngle(meridian, angle)) / 360;
                        float down = Mathf.InverseLerp(1.04f, .115f, p.y);
                        if (fringe)
                        {
                            float along = Mathf.Clamp01((pixel.y - chartY) / 288);
                            // A broad front projection meets at the same coordinate on
                            // overlapping sheets. Near the centre part their original
                            // charts converge to a single point and would pinch the paint.
                            float flat = .5f + p.x * .74f;
                            u = Mathf.Lerp(flat, u, .26f);
                            down = Mathf.Lerp(Mathf.InverseLerp(1.014f, .37f, p.y), .07f + .49f * along, .18f);
                        }
                        ink[i] = new Vector4(u, 1 - (4 + 596 * down) / 1024, cards ? 2 : 1, 0);
                        // Broad crown tones follow a soft dome. Keep the strand tips' authored normals.
                        float dome = .70f * Mathf.SmoothStep(0, 1, Mathf.InverseLerp(.74f, .91f, p.y))
                                   * (1 - Mathf.SmoothStep(0, 1, Mathf.InverseLerp(.98f, 1.02f, p.y)));
                        Vector3 radial = new Vector3(p.x / .064f, (p.y - .77f) / .046f, (p.z + .053f) / .068f).normalized;
                        if (Vector3.Dot(normals[i], radial) < 0) radial = -radial;
                        normals[i] = Vector3.Lerp(normals[i], radial, dome).normalized;
                    }
                    else if (face && pixel.x >= 576 && pixel.x <= 896 && pixel.y >= 1696 && pixel.y <= 2016)
                    {
                        float x = (pixel.x - 736) / 145;
                        float y = (pixel.y - 1856) / 145;
                        ink[i] = new Vector4((158 + 127 * x) / 1024, 1 - (886 - 125 * y) / 1024, 0, -1);
                    }
                    else if (CheekUV(pixel))
                    {
                        float x = Mathf.InverseLerp(-.224f, .224f, p.x);
                        float y = Mathf.InverseLerp(.778f, .555f, p.y);
                        ink[i] = new Vector4((577 + x * 443) / 1024, 1 - (750 + y * 266) / 1024, 0, 1);
                    }
                    else if (!face && weights[i].boneIndex0 == 4 && pixel.x < 256 && pixel.y < 128)
                    {
                        float along = Mathf.Clamp01((pixel.x - 8.5f) / 239);
                        float outward = Mathf.Clamp01((pixel.y - 16.5f) / 96);
                        ink[i] = new Vector4((8 + 680 * along) / 1024, 1 - (730 - 112 * outward) / 1024, -2, 0);
                    }
                    else if (!face && weights[i].boneIndex0 == 2 && Mathf.Abs(uv[i].x - .995f) < .0001f
                        && p.y > .505f && Mathf.Min(colors[i].r, colors[i].g, colors[i].b) > .75f)
                    {
                        float along = Mathf.InverseLerp(0, .078f, Mathf.Abs(p.x));
                        float up = Mathf.InverseLerp(.505f, .549f, p.y);
                        ink[i] = new Vector4((723 + 291 * along) / 1024, 1 - (730 - 110 * up) / 1024, -2, 0);
                    }
                    else if (!face && weights[i].boneIndex0 == 0 && colors[i].r < .34f && colors[i].b > 1.65f * colors[i].r)
                    {
                        float x = Mathf.InverseLerp(-.22f, .22f, p.x);
                        float y = Mathf.InverseLerp(.421f, .182f, p.y);
                        ink[i] = new Vector4((318 + x * 243) / 1024, 1 - (751 + y * 263) / 1024, -1, 0);
                    }
                    else
                    {
                        ink[i] = new Vector4(.5f, .99f, 0, 0);
                        // The dark sailor cloth has a violet shadow and a bluer lit side.
                        Color c = colors[i];
                        if (!face && p.y < .55f && c.b > c.r * 1.65f && c.r < .35f)
                            colors[i] = new Color(c.r * 1.17f, c.g * 1.06f, c.b * 1.23f, c.a);
                    }
                }
            }
            mesh.SetUVs(1, ink.ToList());
            mesh.colors = colors;
            mesh.normals = normals;
        }
    }
}
