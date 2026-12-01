import Foundation
import Security
import ProxyCore
import AuditIdentity
import Darwin

enum SigningIdentity {
    static func process(auditToken: Data) throws -> ProcessIdentity {
        guard auditToken.count == MemoryLayout<audit_token_t>.size else { throw ProxyFailure.invalid("缺少有效的进程身份。") }
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit as String: auditToken] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess else {
            throw ProxyFailure.invalid("调用进程签名验证失败。")
        }
        let uid = auditToken.withUnsafeBytes { CoFishAuditEffectiveUser($0.baseAddress, $0.count) }
        return try information(code, userID: uid)
    }
    private static func information(_ code: SecCode, userID: UInt32) throws -> ProcessIdentity {
        var value: CFDictionary?; var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &value) == errSecSuccess,
              let info = value as? [String: Any], let identifier = info[kSecCodeInfoIdentifier as String] as? String,
              let hash = info[kSecCodeInfoUnique as String] as? Data,
              let executable = info[kSecCodeInfoMainExecutable as String] as? URL else {
            throw ProxyFailure.invalid("无法读取已验证的签名身份。")
        }
        return ProcessIdentity(signingID: identifier, teamID: info[kSecCodeInfoTeamIdentifier as String] as? String ?? "",
                               executablePath: executable.resolvingSymlinksInPath().standardizedFileURL.path,
                               codeHash: hash.map { String(format: "%02x", $0) }.joined(), userID: userID)
    }
    static func target(path: String, userID: UInt32 = getuid()) throws -> TargetApplication {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier, TargetApplication.supportedIDs.contains(identifier) else {
            throw ProxyFailure.invalid("请选择 Codex、Antigravity 或 Claude 桌面应用。")
        }
        let knownTeams = ["com.google.antigravity": "EQHXZ8M8AV", "com.anthropic.claudefordesktop": "Q6L2SF6YDW"]
        let vendor = knownTeams[identifier].map { " and certificate leaf[subject.OU] = \"\($0)\"" } ?? ""
        var code: SecStaticCode?; var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and identifier \"\(identifier)\"\(vendor)" as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else {
            throw ProxyFailure.invalid("应用的开发者签名无效。")
        }
        var value: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &value) == errSecSuccess,
              let info = value as? [String: Any], let team = info[kSecCodeInfoTeamIdentifier as String] as? String else {
            throw ProxyFailure.invalid("无法读取应用的签名团队。")
        }
        var engineRoot: String?
        if identifier == "com.anthropic.claudefordesktop" {
            var entry = passwd(), result: UnsafeMutablePointer<passwd>?
            var buffer = [CChar](repeating: 0, count: 16384)
            let status = buffer.withUnsafeMutableBufferPointer { getpwuid_r(userID, &entry, $0.baseAddress!, $0.count, &result) }
            guard status == 0, result != nil, let home = entry.pw_dir else { throw ProxyFailure.invalid("无法确定 Claude Code 的用户目录。") }
            engineRoot = URL(fileURLWithPath: String(cString: home)).appendingPathComponent("Library/Application Support/Claude/claude-code").resolvingSymlinksInPath().standardizedFileURL.path
        }
        return try TargetApplication(bundlePath: url.path, teamID: team, applicationID: identifier, codeEngineRoot: engineRoot)
    }
}
