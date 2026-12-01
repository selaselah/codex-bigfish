#!/usr/bin/env python3
"""Build and assemble the pure-native 2.5D CoFish macOS app in Builds/RebuiltBigFish.app."""
from pathlib import Path
import json
import plistlib
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
APP = ROOT / "Builds/RebuiltBigFish.app"


def main() -> None:
    if not APP.is_dir():
        raise FileNotFoundError(f"Expected existing app bundle at {APP}")

    # 1. Ensure FishGlassStatus.bundle is up to date
    subprocess.run([sys.executable, str(HERE / "build.py")], check=True)

    # 2. Copy FishGlassStatus.bundle into Contents/PlugIns/
    src_bundle = ROOT / "Assets/DesktopFish/Plugins/macOS/FishGlassStatus.bundle"
    dst_plugins = APP / "Contents/PlugIns"
    dst_bundle = dst_plugins / "FishGlassStatus.bundle"
    dst_plugins.mkdir(parents=True, exist_ok=True)
    if dst_bundle.exists():
        shutil.rmtree(dst_bundle)
    shutil.copytree(src_bundle, dst_bundle, symlinks=True)

    # 3. Copy Puppet2D layered sprites into Contents/Resources/Puppet2D/
    src_puppet = HERE / "Resources/Puppet2D"
    dst_puppet = APP / "Contents/Resources/Puppet2D"
    if dst_puppet.exists():
        shutil.rmtree(dst_puppet)
    shutil.copytree(src_puppet, dst_puppet)

    # 4. Preserve Contents/Resources/Data/app.info while removing heavy unused Unity runtime files
    data_dir = APP / "Contents/Resources/Data"
    data_dir.mkdir(parents=True, exist_ok=True)
    app_info = data_dir / "app.info"
    if not app_info.exists():
        app_info.write_text("LocalCompanions\nBigFatBlueFish\n")
    for item in list(data_dir.iterdir()):
        if item.name != "app.info":
            if item.is_dir():
                shutil.rmtree(item)
            else:
                item.unlink()
    for legacy_dir in [APP / "Contents/Frameworks", APP / "Contents/MonoBleedingEdge", APP / "Contents/Resources/MainMenu.nib"]:
        if legacy_dir.exists():
            if legacy_dir.is_dir():
                shutil.rmtree(legacy_dir)
            else:
                legacy_dir.unlink()

    # 5. Compile pure-native executable Contents/MacOS/BigFatBlueFish
    macos_dir = APP / "Contents/MacOS"
    macos_dir.mkdir(parents=True, exist_ok=True)
    exe_path = macos_dir / "BigFatBlueFish"
    subprocess.run([
        "xcrun", "clang", "-O3", "-arch", "arm64", "-mmacosx-version-min=12.0",
        "-fobjc-arc",
        "-framework", "Cocoa",
        "-framework", "QuartzCore",
        "-framework", "ImageIO",
        "-framework", "AVFoundation",
        "-framework", "CoreMedia",
        "-framework", "CoreVideo",
        "-lcompression",
        str(HERE / "FishCompanionApp.m"),
        "-o", str(exe_path)
    ], check=True)

    # 6. Update Info.plist for pure-native NSApplication launch (keeping version & bundle ID intact)
    version = json.loads((ROOT / "version.json").read_text())
    info_path = APP / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info.pop("NSMainNibFile", None)
    info["NSPrincipalClass"] = "NSApplication"
    info["CFBundleIdentifier"] = "local.desktop.rebuiltbigfish"
    info["CFBundleExecutable"] = "BigFatBlueFish"
    info["CFBundleShortVersionString"] = version["version"]
    info["CFBundleVersion"] = str(version["build"])
    info["CFBundleGetInfoString"] = f"CoFish {version['version']} ({version['build']}) Native 2.5D Companion"
    info_path.write_bytes(plistlib.dumps(info, sort_keys=False))

    # 7. Apply approved CoFish branding, bundled offline Codex Python observer, icon & ad-hoc signature
    subprocess.run([sys.executable, str(HERE / "brand_app.py"), str(APP)], check=True)
    subprocess.run([sys.executable, str(ROOT / "Tools/cofish_version.py"), "check", "--app", str(APP)], check=True)
    print("Built and verified pure-native 2.5D CoFish app:", APP, flush=True)


if __name__ == "__main__":
    main()
