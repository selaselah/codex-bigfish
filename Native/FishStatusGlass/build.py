#!/usr/bin/env python3
"""Build the small AppKit status overlay for the Apple Silicon desktop player."""
from pathlib import Path
import hashlib,json,plistlib,subprocess
root=Path(__file__).resolve().parents[2]
source=Path(__file__).with_name('FishGlassStatus.m')
setup_source=Path(__file__).with_name('FishCodexSetup.m')
proxy_source=Path(__file__).with_name('FishCodexProxy.m')
discovery_source=Path(__file__).with_name('FishProxyDiscovery.m')
proxy_window_source=Path(__file__).with_name('FishTransparentProxyWindow.m')
transparent_source=Path(__file__).with_name('FishTransparentProxy.m')
groups_source=Path(__file__).with_name('FishTaskGroups.m')
active_tasks_source=Path(__file__).with_name('FishActiveTasks.m')
manager_source=Path(__file__).with_name('FishTaskManager.m')
reply_source=Path(__file__).with_name('FishRemoteMessage.m')
dock_source=Path(__file__).with_name('FishPluginDock.m')
transition_source=Path(__file__).with_name('FishDockTransitions.m')
proxy_notice=Path(__file__).with_name('Resources')/'CodexProxyLauncher-MIT.txt'
template=Path(__file__).with_name('Resources')/'CoFish-Menu.pdf'
bundle=root/'Assets/DesktopFish/Plugins/macOS/FishGlassStatus.bundle'
contents=bundle/'Contents'; binary=contents/'MacOS/FishGlassStatus'; manifest=contents/'Resources/build.json'
template_dest=contents/'Resources/CoFish-Menu.pdf'
fingerprint=hashlib.sha256(source.read_bytes()+setup_source.read_bytes()+proxy_source.read_bytes()+discovery_source.read_bytes()+proxy_window_source.read_bytes()+transparent_source.read_bytes()+groups_source.read_bytes()+active_tasks_source.read_bytes()+manager_source.read_bytes()+reply_source.read_bytes()+dock_source.read_bytes()+transition_source.read_bytes()+Path(__file__).read_bytes()+template.read_bytes()+proxy_notice.read_bytes()).hexdigest()
notice_dest=contents/'Resources/CodexProxyLauncher-MIT.txt'
if binary.exists() and manifest.exists() and template_dest.exists() and notice_dest.exists() and notice_dest.read_bytes()==proxy_notice.read_bytes() and template_dest.read_bytes()==template.read_bytes() and json.loads(manifest.read_text()).get('source_sha256')==fingerprint:
    subprocess.run(['codesign','--verify','--strict',str(bundle)],check=True)
    print('AppKit status plugin up to date',flush=True)
else:
    binary.parent.mkdir(parents=True,exist_ok=True);manifest.parent.mkdir(parents=True,exist_ok=True)
    template_dest.write_bytes(template.read_bytes())
    notice_dest.write_bytes(proxy_notice.read_bytes())
    subprocess.run(['xcrun','clang','-arch','arm64','-mmacosx-version-min=12.0','-fobjc-arc','-fvisibility=hidden','-bundle','-framework','Cocoa','-framework','QuartzCore','-framework','UniformTypeIdentifiers','-framework','CFNetwork','-framework','Security',str(source),'-o',str(binary)],check=True)
    (contents/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='FishGlassStatus',CFBundleIdentifier='local.desktop.rebuiltbigfish.statusglass',CFBundleName='FishGlassStatus',CFBundlePackageType='BNDL',CFBundleVersion='1',CFBundleShortVersionString='1.0',LSMinimumSystemVersion='12.0')))
    manifest.write_text(json.dumps(dict(source_sha256=fingerprint,architecture='arm64',minimum_macos='12.0',system_liquid_glass_macos='26.0'),indent=2)+'\n')
    subprocess.run(['codesign','--force','--sign','-','--timestamp=none',str(bundle)],check=True)
    subprocess.run(['codesign','--verify','--strict',str(bundle)],check=True)
    print('Built AppKit status plugin',flush=True)
