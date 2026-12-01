#!/usr/bin/env python3
"""Generate the dependency-free Xcode project. Does not build, sign or install."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parent


def ident(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()


def quote(value):
    return json.dumps(value)


def generate():
    objects = {}

    def add(key, isa, **props):
        objects[ident(key)] = {"isa": isa, **props}
        return ident(key)

    files = {}
    for path in sorted([*ROOT.glob("App/*.swift"), *ROOT.glob("Extension/*.swift"), *ROOT.glob("Shared/*.swift"), *ROOT.glob("Sources/ProxyCore/*.swift"), *ROOT.glob("Config/*")]):
        if path.name == "Local.xcconfig":
            continue
        relative = str(path.relative_to(ROOT))
        kind = "sourcecode.swift" if path.suffix == ".swift" else "text.xcconfig" if path.suffix == ".xcconfig" else "text.plist.xml"
        files[relative] = add("file:" + relative, "PBXFileReference", lastKnownFileType=kind, path=relative, sourceTree="<group>")

    product_specs = {
        "ProxyCore": ("archive.ar", "libProxyCore.a", "com.apple.product-type.library.static"),
        "CoFishProxyExtension": ("wrapper.system-extension", "$(COFISH_PROXY_BUNDLE_ID).ProxyExtension.systemextension", "com.apple.product-type.system-extension"),
        "CoFishProxy": ("wrapper.application", "CoFish Proxy.app", "com.apple.product-type.application"),
    }
    products = {name: add("product:" + name, "PBXFileReference", explicitFileType=kind, path=path, sourceTree="BUILT_PRODUCTS_DIR") for name, (kind, path, _) in product_specs.items()}
    pg = add("products", "PBXGroup", children=list(products.values()), name="Products", sourceTree="<group>")
    group = add("main-group", "PBXGroup", children=list(files.values()) + [pg], sourceTree="<group>")

    def config_list(name, settings, base=True):
        configs = []
        for mode in ("Debug", "Release"):
            conf = dict(settings)
            conf["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone" if mode == "Debug" else "-O"
            if mode == "Debug" and name in ("CoFishProxy", "CoFishProxyExtension"):
                conf["CODE_SIGN_ENTITLEMENTS"] = "Config/App-Development.entitlements" if name == "CoFishProxy" else "Config/Extension-Development.entitlements"
            extras = {"baseConfigurationReference": files["Config/Shared.xcconfig"]} if base else {}
            configs.append(add(name + ":" + mode, "XCBuildConfiguration", name=mode, buildSettings=conf, **extras))
        return add(name + ":configs", "XCConfigurationList", buildConfigurations=configs, defaultConfigurationIsVisible=0, defaultConfigurationName="Release")

    def dependency(owner, target):
        proxy = add(owner + ":proxy:" + target, "PBXContainerItemProxy", containerPortal=ident("project"), proxyType=1, remoteGlobalIDString=ident("target:" + target), remoteInfo=target)
        return add(owner + ":dependency:" + target, "PBXTargetDependency", target=ident("target:" + target), targetProxy=proxy)

    targets = []
    for name, (_, _, product_type) in product_specs.items():
        sources = [p for p in files if p.endswith(".swift") and (
            p.startswith("Sources/") if name == "ProxyCore" else
            p.startswith("Extension/") or p == "Shared/SigningIdentity.swift" if name == "CoFishProxyExtension" else
            p.startswith("App/") or p.startswith("Shared/")
        )]
        build_files = [add(name + ":source:" + p, "PBXBuildFile", fileRef=files[p]) for p in sources]
        source_phase = add(name + ":sources", "PBXSourcesBuildPhase", buildActionMask=2147483647, files=build_files, runOnlyForDeploymentPostprocessing=0)
        linked = []
        deps = []
        if name != "ProxyCore":
            linked.append(add(name + ":link-core", "PBXBuildFile", fileRef=products["ProxyCore"]))
            deps.append(dependency(name, "ProxyCore"))
        frameworks = add(name + ":frameworks", "PBXFrameworksBuildPhase", buildActionMask=2147483647, files=linked, runOnlyForDeploymentPostprocessing=0)
        phases = [source_phase, frameworks]
        settings = {"PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_MODULE_NAME": name, "SDKROOT": "macosx", "SWIFT_INCLUDE_PATHS": "$(BUILT_PRODUCTS_DIR) $(SRCROOT)/AuditIdentity", "SKIP_INSTALL": "YES"}
        if name == "ProxyCore":
            settings.update(DEFINES_MODULE="YES", MACH_O_TYPE="staticlib", CODE_SIGNING_ALLOWED="NO", ENABLE_APP_SANDBOX="NO")
        else:
            app = name == "CoFishProxy"
            settings.update(PRODUCT_BUNDLE_IDENTIFIER="$(COFISH_PROXY_BUNDLE_ID)" + ("" if app else ".ProxyExtension"),
                            PRODUCT_NAME="CoFish Proxy" if app else "$(PRODUCT_BUNDLE_IDENTIFIER)",
                            INFOPLIST_FILE="Config/App-Info.plist" if app else "Config/Extension-Info.plist",
                            CODE_SIGN_ENTITLEMENTS="Config/App.entitlements" if app else "Config/Extension.entitlements",
                            ENABLE_APP_SANDBOX="NO" if app else "YES", GENERATE_INFOPLIST_FILE="NO")
            if app:
                embed_file = add("embed-extension-file", "PBXBuildFile", fileRef=products["CoFishProxyExtension"], settings={"ATTRIBUTES": ["CodeSignOnCopy", "RemoveHeadersOnCopy"]})
                phases.append(add("embed-extension", "PBXCopyFilesBuildPhase", buildActionMask=2147483647, dstPath="$(CONTENTS_FOLDER_PATH)/Library/SystemExtensions", dstSubfolderSpec=16, files=[embed_file], name="Embed System Extension", runOnlyForDeploymentPostprocessing=0))
                deps.append(dependency(name, "CoFishProxyExtension")); settings["SKIP_INSTALL"] = "NO"
        targets.append(add("target:" + name, "PBXNativeTarget", name=name, productName=name, productReference=products[name], productType=product_type, buildPhases=phases, buildRules=[], dependencies=deps, buildConfigurationList=config_list(name, settings)))

    add("project", "PBXProject", attributes={"LastUpgradeCheck": "1600", "BuildIndependentTargetsInParallel": "YES"}, buildConfigurationList=config_list("project", {}, base=False), compatibilityVersion="Xcode 15.0", developmentRegion="en", hasScannedForEncodings=0, knownRegions=["en", "zh-Hans", "Base"], mainGroup=group, productRefGroup=pg, projectDirPath="", projectRoot="", targets=targets)

    def render(value):
        if isinstance(value, dict):
            return "{ " + " ".join(quote(k) + " = " + render(v) + ";" for k, v in value.items()) + " }"
        if isinstance(value, list):
            return "( " + ", ".join(render(v) for v in value) + ("," if value else "") + " )"
        return str(value) if isinstance(value, int) else quote(value)

    project = ROOT / "CoFishProxy.xcodeproj"
    project.mkdir(exist_ok=True)
    (project / "project.pbxproj").write_text("// !$*UTF8*$!\n" + render({"archiveVersion": 1, "classes": {}, "objectVersion": 60, "objects": objects, "rootObject": ident("project")}) + "\n")
    schemes = project / "xcshareddata/xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    (schemes / "CoFishProxy.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident('target:CoFishProxy')}" BuildableName="CoFish Proxy.app" BlueprintName="CoFishProxy" ReferencedContainer="container:CoFishProxy.xcodeproj"/></BuildActionEntry>
</BuildActionEntries></BuildAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident('target:CoFishProxy')}" BuildableName="CoFish Proxy.app" BlueprintName="CoFishProxy" ReferencedContainer="container:CoFishProxy.xcodeproj"/></BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"/>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')


if __name__ == "__main__":
    generate()
