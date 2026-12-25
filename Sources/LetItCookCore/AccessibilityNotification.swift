import Foundation

/// Content and decision rules for the Accessibility permission notification shown during `letitcook setup`.
/// Kept free of system calls so every scenario is unit tested.
public enum AccessibilityNotificationPolicy {
    public static let appName = "LetItCook"
    public static let identifierPrefix = "io.github.chandansgowda.letitcook.accessibility-permission"
    public static let identifier = identifierPrefix
    public static let title = "LetItCook needs input control"
    public static var body: String {
        if shouldRequestSystemAccessibilityPrompt() { return "Click to open Accessibility settings." }
        return settingsURL() == privacySecurityRootURL
            ? "Review Privacy & Security. Setup checks existing access only."
            : "Click to review Accessibility. Only designated assistive apps appear there."
    }

    /// Best-effort System Settings anchor observed on macOS 27.4. This never requests access.
    public static let designatedAppsURLString = "x-apple.systempreferences:com.apple.preference.security?Privacy_AccessibilityApps"
    /// On macOS 14–26, `Privacy_Accessibility` opens System Settings > Privacy & Security > Accessibility.
    public static let legacySettingsURLString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    /// Fallback root pane if direct sub-pane navigation is ever unsupported.
    public static let privacySecurityRootURLString = "x-apple.systempreferences:com.apple.preference.security"
    public static let privacySecurityRootURL = URL(string: privacySecurityRootURLString)!

    public static var currentMacOSMajorVersion: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }

    public static func makeRequestIdentifier(sessionID: String = UUID().uuidString) -> String {
        "\(identifierPrefix).\(sessionID)"
    }

    public static func isAccessibilityNotificationIdentifier(_ candidate: String) -> Bool {
        candidate == identifierPrefix || candidate.hasPrefix("\(identifierPrefix).")
    }

    public static func settingsURLString(
        macOSMajorVersion: Int = currentMacOSMajorVersion,
        macOSMinorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.minorVersion
    ) -> String {
        if macOSMajorVersion < 27 { return legacySettingsURLString }
        // Never fall back to Privacy_Accessibility on 27+, where it can lead to Override.
        if macOSMajorVersion == 27 && macOSMinorVersion < 3 { return privacySecurityRootURLString }
        return designatedAppsURLString
    }

    public static func settingsURL(
        macOSMajorVersion: Int = currentMacOSMajorVersion,
        macOSMinorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.minorVersion
    ) -> URL {
        URL(string: settingsURLString(macOSMajorVersion: macOSMajorVersion, macOSMinorVersion: macOSMinorVersion))!
    }

    /// On macOS 27+, `AXIsProcessTrustedWithOptions` triggers Apple's "System & App Protection Override"
    /// prompt instead of Accessibility. Never request System & App Protection Override permission.
    public static func shouldRequestSystemAccessibilityPrompt(macOSMajorVersion: Int = currentMacOSMajorVersion) -> Bool {
        macOSMajorVersion < 27
    }

    /// The bundled helper checks event posting. Only the lock session creates the active filter.
    public static func preflightSummary(_ reply: String?) -> String {
        switch reply {
        case "granted": return "Event posting allowed. Input filtering remains unverified."
        case "missing": return "Event posting unavailable. Run `letitcook setup` for details."
        default: return "Could not check event posting. Check the app path and signature."
        }
    }

    public static func manualFallbackLines(
        macOSMajorVersion: Int = currentMacOSMajorVersion,
        macOSMinorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.minorVersion
    ) -> [String] {
        guard shouldRequestSystemAccessibilityPrompt(macOSMajorVersion: macOSMajorVersion) else {
            let guidance = macOSMajorVersion == 27 && macOSMinorVersion < 3
                ? "   Review Device Control and Data Access."
                : "   Select Accessibility. It lists designated assistive apps only. This build lacks that entitlement."
            return [
                "   Open System Settings → Privacy & Security.",
                guidance,
                "   Setup checks existing access only. If missing, press Ctrl-C to stop.",
                "   Use an authorized copy or run `letitcook --apple-lock` for Apple's lock screen.",
            ]
        }
        return [
            "   Manual fallback:",
            "     1. Open System Settings → Privacy & Security → Accessibility",
            "     2. Enable LetItCook",
            "     Or run in another terminal:",
            "       open \"\(settingsURLString(macOSMajorVersion: macOSMajorVersion))\"",
        ]
    }

    public enum Authorization: String, Equatable, Sendable {
        case notDetermined
        case authorized
        case denied
    }

    public enum Action: Equatable, Sendable {
        case skipAlreadyGranted
        case requestAuthorization
        case sendNotification
        case skipDuplicate
        case showManualFallback
    }

    /// Allows one fresh notification per `letitcook setup` invocation when Accessibility permission
    /// is missing, preventing duplicates only within the same setup session.
    public static func decide(
        accessibilityGranted: Bool,
        authorization: Authorization,
        sentInSession: Bool,
        requestedAuthorization: Bool = false
    ) -> Action {
        guard !accessibilityGranted else { return .skipAlreadyGranted }
        switch authorization {
        case .notDetermined:
            return requestedAuthorization ? .showManualFallback : .requestAuthorization
        case .denied:
            return .showManualFallback
        case .authorized:
            return sentInSession ? .skipDuplicate : .sendNotification
        }
    }

    /// Opens Accessibility settings only when the user clicks our Accessibility notification,
    /// ignoring dismissals and any other notification identifiers.
    public static func shouldOpenSettings(
        notificationIdentifier: String,
        actionIdentifier: String,
        defaultActionIdentifier: String
    ) -> Bool {
        isAccessibilityNotificationIdentifier(notificationIdentifier) && actionIdentifier == defaultActionIdentifier
    }

    /// True when macOS LaunchServices launches LetItCook.app directly (no TTY, parent PID 1,
    /// and no CLI subcommands/flags), such as when clicking a notification after the CLI exits.
    public static func isLaunchServicesActivation(
        arguments: [String],
        hasTTY: Bool,
        parentPID: Int32
    ) -> Bool {
        guard !hasTTY, parentPID == 1 else { return false }
        return stripSystemArguments(arguments).isEmpty
    }

    /// Removes arguments injected by macOS LaunchServices or Cocoa runtime on app activation.
    public static func stripSystemArguments(_ arguments: [String]) -> [String] {
        var filtered: [String] = []
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg.hasPrefix("-psn_") {
                index += 1
                continue
            }
            if arg == "-NSDocumentRevisionsDebugMode" || arg == "-ApplePersistenceIgnoreState" {
                index += min(2, arguments.count - index)
                continue
            }
            filtered.append(arg)
            index += 1
        }
        return filtered
    }
}
