#!/usr/bin/env python3
"""Apply CoFish's name and approved native icon while retaining Unity's identity."""
from pathlib import Path
import argparse
import plistlib
import subprocess
import tempfile
import shutil
import json
import hashlib
import os
import sys


def apply_display_name(app: Path) -> None:
    root = Path(__file__).resolve().parents[2]
    sys.path.insert(0, str(root / 'Tools'))
    from cofish_version import check, validate_app
    version = check(root)
    app = app.resolve()
    if app != (root / 'Builds/RebuiltBigFish.app').resolve():
        raise ValueError('Branding is restricted to this checkout\'s rebuilt application')
    info = app / 'Contents/Info.plist'
    data = plistlib.loads(info.read_bytes())
    if data.get('CFBundleIdentifier') != 'local.desktop.rebuiltbigfish':
        raise ValueError('The original/reference application must not be renamed')
    # A native-only refresh must not relabel an older Unity player as a new
    # release. The Unity build callback supplies both bundle version fields.
    validate_app(app, version)
    identity = app / 'Contents/Resources/Data/app.info'
    if identity.read_text().splitlines() != ['LocalCompanions', 'BigFatBlueFish']:
        raise ValueError('Unexpected Unity company/product identity; preserve the shared state path')
    # The native integration plugin already targets macOS12; do not advertise
    # Unity's historical10.13 minimum for this Apple Silicon application.
    data['LSMinimumSystemVersion'] = '12.0'
    resources=app/'Contents/Resources'
    subprocess.run([sys.executable, str(Path(__file__).with_name('bundle_observer.py')),
                    '--app', str(app)], check=True)
    stamp=resources/'CoFish-Branding.json'
    catalog=resources/'Assets.car'
    digest=lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
    if catalog.exists():
        owned=json.loads(stamp.read_text()) if stamp.exists() else {}
        if owned.get('files',{}).get('Assets.car')!=digest(catalog):
            raise ValueError('Refusing to overwrite an unknown existing asset catalog')
    selected=root/'Design/CoFish/Icon-v6/CoFish.icon'
    work=root/'work';work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='cofish-icon-',dir=work) as temp:
        output=Path(temp)
        subprocess.run(['xcrun','actool',str(selected),'--compile',str(output),
                        '--platform','macosx','--minimum-deployment-target',data['LSMinimumSystemVersion'],
                        '--target-device','mac','--app-icon','CoFish',
                        '--output-partial-info-plist',str(output/'Icon-Info.plist'),
                        '--output-format','human-readable-text','--warnings','--notices'],check=True)
        icon_info=plistlib.loads((output/'Icon-Info.plist').read_bytes())
        if set(icon_info)!={'CFBundleIconFile','CFBundleIconName'} or icon_info['CFBundleIconName']!='CoFish':
            raise ValueError('Unexpected icon compiler metadata')
        for name in ['Assets.car','CoFish.icns']:
            if not (output/name).is_file(): raise ValueError('Missing compiled icon '+name)
        for name in ['Assets.car','CoFish.icns']: shutil.copy2(output/name,resources/name)
        data.update(icon_info)
        # Unity's legacy player path uses a literal resource filename. Keep
        # that reference explicit while IconName selects the native icon stack.
        data['CFBundleIconFile'] = 'CoFish.icns'
    stamp.write_text(json.dumps({'source':str(selected.relative_to(root)),
                     'files':{name:digest(resources/name) for name in ['Assets.car','CoFish.icns']}},indent=2)+'\n')
    data['CFBundleName'] = 'CoFish'
    data['CFBundleDisplayName'] = 'CoFish'
    info.write_bytes(plistlib.dumps(data, sort_keys=False))
    (resources / 'CoFish-Version.json').write_text(json.dumps(version, indent=2) + '\n')
    subprocess.run(['codesign', '--force', '--sign', '-', '--timestamp=none',
                    '--preserve-metadata=identifier,entitlements,flags', str(app)], check=True)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    # Updating files inside the bundle alone leaves the package directory's
    # date unchanged. Refresh only this app's Launch Services record so Dock
    # does not keep the previous icon registration.
    os.utime(app, None)
    subprocess.run(['/System/Library/Frameworks/CoreServices.framework/Frameworks/'
                    'LaunchServices.framework/Support/lsregister','-f',str(app)],check=True)
    print('CoFish name/native app icon applied; bundle ID, executable and Unity storage identity retained', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    apply_display_name(parser.parse_args().app)
