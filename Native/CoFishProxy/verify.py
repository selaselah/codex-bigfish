#!/usr/bin/env python3
"""Development verification only: compile/test, never install or enable NE."""
import argparse
import json
import os
import platform
import plistlib
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=REPO / "work/proxy-companion-validation")
    args = parser.parse_args()
    output = args.output.resolve()
    # Keep all compiler/cache outputs out of both the source tree and live app.
    if ROOT == output or ROOT in output.parents or (REPO / "Builds") == output or (REPO / "Builds") in output.parents:
        parser.error("Use an isolated output directory outside Native/CoFishProxy and Builds")
    output.mkdir(parents=True, exist_ok=True)
    results = []

    def run(name, command, env=None):
        result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
        (output / (name + ".log")).write_text(result.stdout)
        results.append({"check": name, "passed": result.returncode == 0})
        print(name + ": " + ("PASS" if result.returncode == 0 else "FAIL"), flush=True)
        if result.returncode:
            print(result.stdout[-10000:], file=sys.stderr)
            raise subprocess.CalledProcessError(result.returncode, command)
        return result.stdout

    try:
        fixture = output / "control-test-client"
        run("compile-control-fixture", ["xcrun", "clang", "-Wall", "-Wextra", "-Werror", "Tests/Fixtures/control_client.c", "-o", str(fixture)])
        run("sign-control-fixture", ["codesign", "--force", "--sign", "-", "--identifier", "local.desktop.rebuiltbigfish", str(fixture)])
        env = dict(os.environ, COFISH_PROXY_TEST_CLIENT=str(fixture))
        run("swift-tests", ["xcrun", "swift", "test", "--package-path", str(ROOT), "--scratch-path", str(output / "SwiftBuild")], env=env)
        binary = run("module-path", ["xcrun", "swift", "build", "--show-bin-path", "--package-path", str(ROOT), "--scratch-path", str(output / "SwiftBuild")]).strip()
        arch = "arm64" if platform.machine() == "arm64" else "x86_64"
        flags = ["xcrun", "swiftc", "-typecheck", "-warnings-as-errors", "-swift-version", "5", "-target", arch + "-apple-macos13.0", "-I", binary, "-I", str(ROOT / "AuditIdentity")]
        shared = ["Shared/SigningIdentity.swift", "Shared/SecurePairingStore.swift", "Shared/ControlSocket.swift"]
        run("app-typecheck", flags + shared + ["App/ProxyController.swift", "App/CoFishProxyApp.swift"])
        run("extension-typecheck", flags + ["Shared/SigningIdentity.swift", "Extension/TransparentProxyProvider.swift", "Extension/main.swift"])
        run("xcode-project", ["xcodebuild", "-list", "-project", "CoFishProxy.xcodeproj"])
        for path in sorted((ROOT / "Config").glob("*.plist")) + sorted((ROOT / "Config").glob("*.entitlements")):
            plistlib.loads(path.read_bytes())
        results.append({"check": "property-lists", "passed": True})
    finally:
        (output / "Verification.json").write_text(json.dumps({
            "checks": results,
            "formal_build": False,
            "installed_or_activated_extension": False,
            "signed_integration_verified": False,
            "modified_system_network": False,
            "codex_restarted": False
        }, indent=2) + "\n")


if __name__ == "__main__":
    main()
