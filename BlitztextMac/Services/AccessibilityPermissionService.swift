import AppKit
import ApplicationServices

@MainActor
enum AccessibilityPermissionService {
    private static var hasPromptedThisSession = false

    /// macOS 27.3 or later: pasting needs the protection override, which can be limited to
    /// chosen apps (`AccessibilityGrant`).
    nonisolated static var hasProtectionOverride: Bool {
        AccessibilityGrantCheck.hasProtectionOverride(ProcessInfo.processInfo.operatingSystemVersion)
    }

    /// The option key and value for a check against all applications. The 27.3 SDK (Xcode
    /// 27.3, 27C47) declares them as `kAXTrustedCheckOptionTargetBundleIdentifier` and
    /// `kAXTrustedCheckTargetAllApplications` with exactly these values (checked); the string
    /// values keep the app building with older SDKs. If a value ever changed, macOS would
    /// ignore the key and the check would answer like `AXIsProcessTrusted()`, which reads as
    /// a full grant.
    private static let targetBundleIdentifierKey = "AXTrustedCheckOptionTargetBundleIdentifier"
    private static let allApplicationsTarget = "*"

    static func currentStatus() -> Bool {
        AXIsProcessTrusted()
    }

    /// What the system says about the grant, without prompting. Below 27.3 only
    /// `AXIsProcessTrusted()` is asked, as before.
    static func currentSignals() -> AccessibilityGrantSignals {
        let trusted = AXIsProcessTrusted()
        guard hasProtectionOverride, trusted else {
            return AccessibilityGrantSignals(processTrusted: trusted, allApplications: nil, postEventPreflight: nil)
        }
        let options = [targetBundleIdentifierKey: allApplicationsTarget] as CFDictionary
        return AccessibilityGrantSignals(
            processTrusted: trusted,
            allApplications: AXIsProcessTrustedWithOptions(options),
            postEventPreflight: CGPreflightPostEventAccess()
        )
    }

    static func isTrusted(promptIfNeeded: Bool) -> Bool {
        let shouldPrompt = promptIfNeeded && !hasPromptedThisSession
        if shouldPrompt {
            hasPromptedThisSession = true
        }

        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: shouldPrompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func requestPermissionPrompt() -> Bool {
        hasPromptedThisSession = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// From 27.3 on, macOS shows no dialog for Accessibility any more; the user adds the app
    /// in the protection override list. Asking to post events reportedly lists Blitztext
    /// there as a recent request. Only on 27.3 or later and only from the user's click.
    static func requestProtectionOverride() {
        guard hasProtectionOverride else { return }
        hasPromptedThisSession = true
        _ = CGRequestPostEventAccess()
    }

    /// Removes the Accessibility entry for this bundle ID. After an update macOS can keep a stale
    /// entry that shows as enabled but no longer matches the app; only removing it helps.
    /// Never from 27.3 on: removing a grant made before 27.3 would put the user into the new,
    /// stricter flow.
    nonisolated static func resetPermission() async -> Bool {
        if hasProtectionOverride { return false }
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        return await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "Accessibility", bundleID]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }

    static func openSystemSettings() {
        var addresses = ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]
        if hasProtectionOverride {
            // Reportedly opens the protection override on 27.3; the older address stays as
            // the fallback, then the Privacy & Security page itself.
            addresses = [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
            ]
        }
        for address in addresses {
            if let url = URL(string: address), NSWorkspace.shared.open(url) { return }
        }
    }
}
