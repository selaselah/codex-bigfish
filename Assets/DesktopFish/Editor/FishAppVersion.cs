using System;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;
using UnityEditor;
using UnityEditor.Build;
using UnityEditor.Build.Reporting;
using UnityEngine;

namespace DesktopFish.Editor
{
    // Apply to every macOS build entry, including saved-scene runtime builds.
    public sealed class FishAppVersion : IPreprocessBuildWithReport
    {
        [Serializable] sealed class VersionInfo { public string version; public int build; }
        public int callbackOrder => -1000;
        public void OnPreprocessBuild(BuildReport report)
        {
            if(report.summary.platform==BuildTarget.StandaloneOSX)Apply();
        }
        public static void Apply()
        {
            string path=Path.Combine(Directory.GetParent(Application.dataPath).FullName,"version.json");
            var info=JsonUtility.FromJson<VersionInfo>(File.ReadAllText(path));
            if(info==null||info.version==null||!Regex.IsMatch(info.version,@"\A(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\z")||info.build<1||info.build>9999)
                throw new BuildFailedException("Invalid CoFish version.json: expected X.Y.Z and build1..9999");
            PlayerSettings.bundleVersion=info.version;
            PlayerSettings.macOS.buildNumber=info.build.ToString(CultureInfo.InvariantCulture);
            Debug.Log("CoFish application version: "+info.version+" ("+info.build+")");
        }
    }
}
