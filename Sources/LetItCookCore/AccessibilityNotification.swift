import Foundation

/// Content and decision rules for the Accessibility permission notification shown during `letitcook setup`.
/// Kept free of system calls so every scenario is unit tested.
public enum AccessibilityNotificationPolicy {
    public static let appName = "LetItCook"
    public static let identifier = "io.github.chandansgowda.letitcook.accessibility-permission"
    public static let title = "Accessibility Permission Required"
    public static let body = "Click here to grant Accessibility permission."

    /// On macOS 27+, `Privacy_Accessibility` was renamed to "System & App Protection Override",
    /// while `Privacy_AccessibilityApps` opens System Settings > Privacy & Security > Accessibility.
    public static let macOS27SettingsURLString = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AccessibilityApps"
    /// On macOS 14–26, `Privacy_Accessibility` opens System Settings > Privacy & Security > Accessibility.
    public static let legacySettingsURLString = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
    /// Fallback root pane if direct sub-pane navigation is ever unsupported.
    public static let privacySecurityRootURLString = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    public static let privacySecurityRootURL = URL(string: privacySecurityRootURLString)!

    public static var currentMacOSMajorVersion: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }

    public static func settingsURLString(macOSMajorVersion: Int = currentMacOSMajorVersion) -> String {
        macOSMajorVersion >= 27 ? macOS27SettingsURLString : legacySettingsURLString
    }

    public static func settingsURL(macOSMajorVersion: Int = currentMacOSMajorVersion) -> URL {
        URL(string: settingsURLString(macOSMajorVersion: macOSMajorVersion))!
    }

    /// On macOS 27+, `AXIsProcessTrustedWithOptions` triggers Apple's "System & App Protection Override"
    /// prompt instead of Accessibility. Never request System & App Protection Override permission.
    public static func shouldRequestSystemAccessibilityPrompt(macOSMajorVersion: Int = currentMacOSMajorVersion) -> Bool {
        macOSMajorVersion < 27
    }

    public static func manualFallbackLines(macOSMajorVersion: Int = currentMacOSMajorVersion) -> [String] {
        [
            "   Notifications are disabled for LetItCook. Open Accessibility settings manually:",
            "     System Settings → Privacy & Security → Accessibility",
            "   Or run in another terminal:",
            "     open \"\(settingsURLString(macOSMajorVersion: macOSMajorVersion))\"",
        ]
    }

    public static let privacySecurityFallbackLines = [
        "   Opened System Settings → Privacy & Security.",
        "   Select Accessibility and switch on LetItCook.",
    ]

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

    public static func decide(
        accessibilityGranted: Bool,
        authorization: Authorization,
        sentInSession: Bool,
        activeNotificationIDs: Set<String>
    ) -> Action {
        guard !accessibilityGranted else { return .skipAlreadyGranted }
        switch authorization {
        case .notDetermined:
            return .requestAuthorization
        case .denied:
            return .showManualFallback
        case .authorized:
            if sentInSession || activeNotificationIDs.contains(identifier) {
                return .skipDuplicate
            }
            return .sendNotification
        }
    }

    /// Opens Accessibility settings only when the user clicks our Accessibility notification,
    /// ignoring dismissals and any other notification identifiers.
    public static func shouldOpenSettings(
        notificationIdentifier: String,
        actionIdentifier: String,
        defaultActionIdentifier: String
    ) -> Bool {
        notificationIdentifier == identifier && actionIdentifier == defaultActionIdentifier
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
