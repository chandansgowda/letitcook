import AppKit
import LetItCookCore
import UserNotifications
import Security

/// Delivers the Accessibility permission notification inside LetItCook.app and handles
/// clicks both while `letitcook setup` is running and if clicked after the CLI exits.
final class AccessibilityNotifier: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    enum Mode {
        case setupWatch(statusFile: URL?, callerPID: pid_t?)
        case launchActivation
    }

    enum NavigationOutcome {
        case openedAccessibility
        case openedPrivacySecurityFallback
    }

    /// Idle grace period after the CLI exits so post-exit clicks respond immediately,
    /// with LaunchServices cold-launch handling clicks after this window as well.
    private static let postExitGraceSeconds: TimeInterval = 1800
    private static let launchActivationTimeout: TimeInterval = 3

    static var pidFile: URL {
        FileManager.default.temporaryDirectory.appending(path: "letitcook-notify-\(getuid()).pid")
    }

    static var canUseNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private let mode: Mode
    private let sessionRequestID = AccessibilityNotificationPolicy.makeRequestIdentifier()
    private var sentInSession = false
    private var schedulingInFlight = false
    private var requestedAuthorization = false
    private var reportedDenied = false
    private var asyncWorkInFlight = false
    private var handlingClick = false
    private var callerExitedAt: Date?
    private var timer: Timer?
    private var signals: [DispatchSourceSignal] = []

    init(mode: Mode) {
        self.mode = mode
        super.init()
    }

    // MARK: Entry points

    /// Starts a single LetItCook.app notification watcher for `letitcook setup` and returns its status file.
    static func startForSetup() -> URL {
        Store.log("notification setup pid=\(getpid()) executable=\(Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? "unknown")")
        stopExisting(cleanNotifications: false)
        let statusFile = FileManager.default.temporaryDirectory.appending(path: "letitcook-notify-status-\(UUID().uuidString)")
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else {
            Store.log("notification unavailable: executable is not running from LetItCook.app bundle")
            try? Data("denied".utf8).write(to: statusFile, options: .atomic)
            return statusFile
        }
        let output = Commands.run("/usr/bin/open", [
            "-n", "-g", "-a", app.path, "--args",
            "__notify", "--status", statusFile.path, "--caller", "\(getpid())",
        ])
        Store.log("notification launch requested bundle=\(app.path) output=\(output)")
        return statusFile
    }

    static func readStatus(from url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    /// Stops an existing notification watcher. Sends SIGTERM when Accessibility is granted
    /// (which removes stale notifications) or SIGUSR1 when handing off to a new setup run.
    static func stopExisting(cleanNotifications: Bool) {
        guard let raw = try? String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              let pid = pid_t(raw), pid > 0, pid != getpid(), Store.isOurs(pid) else {
            Store.remove(pidFile)
            return
        }
        Store.log("notification watcher handoff pid=\(pid) cleanup=\(cleanNotifications)")
        kill(pid, cleanNotifications ? SIGTERM : SIGUSR1)
        for _ in 0..<20 {
            if kill(pid, 0) != 0 { break }
            usleep(20_000)
        }
    }

    static func runSetupWatch(statusPath: String?, callerPID: pid_t?) -> Never {
        let statusURL = statusPath.map { URL(filePath: $0) }
        guard canUseNotifications else {
            Store.log("notification unavailable: missing .app bundle or CFBundleIdentifier")
            if let statusURL { try? Data("denied".utf8).write(to: statusURL, options: .atomic) }
            exit(0)
        }
        let notifier = AccessibilityNotifier(mode: .setupWatch(statusFile: statusURL, callerPID: callerPID))
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: 0)
        var result = SecStaticCodeCreateWithPath(app as CFURL, flags, &code)
        if let code, result == errSecSuccess {
            result = SecStaticCodeCheckValidity(code, flags, nil)
        }
        Store.log("notification watcher pid=\(getpid()) caller=\(callerPID ?? 0) id=\(notifier.sessionRequestID) app=\(app.path) signature=\(result)")
        guard result == errSecSuccess, code != nil else {
            notifier.writeStatus("invalid-signature")
            exit(1)
        }
        notifier.writePIDFile()
        UNUserNotificationCenter.current().delegate = notifier
        runApp(notifier)
    }

    /// Invoked when macOS LaunchServices launches LetItCook.app with no CLI arguments
    /// (for example, when a user clicks the notification after all LetItCook processes exited).
    static func runLaunchActivation() -> Never {
        guard canUseNotifications else { exit(0) }
        let notifier = AccessibilityNotifier(mode: .launchActivation)
        UNUserNotificationCenter.current().delegate = notifier
        runApp(notifier)
    }

    /// Attaches a click delegate in other long-running app sessions (such as LockSession)
    /// so notification clicks are never dropped if another LetItCook.app instance is active.
    static let sharedClickReceiver = ClickOnlyDelegate()
    static func installClickReceiverIfPossible() {
        guard canUseNotifications else { return }
        UNUserNotificationCenter.current().delegate = sharedClickReceiver
    }

    // MARK: NSApplicationDelegate

    func applicationWillFinishLaunching(_: Notification) {
        if Self.canUseNotifications {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    func applicationDidFinishLaunching(_: Notification) {
        installSignalHandlers()
        switch mode {
        case .launchActivation:
            // Exit quietly if launched without a notification click (e.g. double-clicked in Finder)
            // so System Settings is only ever opened by an actual notification click.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchActivationTimeout) { [self] in
                if !handlingClick { exit(0) }
            }
        case .setupWatch:
            if Permission.granted {
                writeStatus("already-granted")
                clearAccessibilityNotifications { [self] in shutdown(code: 0) }
                return
            }
            evaluateAndNotify()
            timer = .scheduledTimer(withTimeInterval: 1.0, repeats: true) { [self] _ in tick() }
        }
    }

    // MARK: Notification flow

    private func evaluateAndNotify() {
        guard !Permission.granted else {
            writeStatus("already-granted")
            clearAccessibilityNotifications { [self] in shutdown(code: 0) }
            return
        }
        guard !schedulingInFlight else { return }

        let center = UNUserNotificationCenter.current()
        asyncWorkInFlight = true
        center.getNotificationSettings { [self] settings in
            center.getPendingNotificationRequests { pending in
                center.getDeliveredNotifications { delivered in
                    let stalePending = pending.map(\.identifier).filter(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier)
                    let staleDelivered = delivered.map(\.request.identifier).filter(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier)
                    let auth = Self.mapAuthorization(settings)
                    let bannersVisible = settings.alertSetting == .enabled && settings.alertStyle != .none

                    if !self.reportedDenied || auth == .authorized {
                        Store.log(
                            "notification state: auth=\(Self.describe(settings.authorizationStatus)), " +
                            "alert=\(Self.describe(settings.alertSetting)), " +
                            "notificationCenter=\(Self.describe(settings.notificationCenterSetting)), " +
                            "style=\(Self.describe(settings.alertStyle)), " +
                            "pending=\(stalePending.count)/\(pending.count), " +
                            "delivered=\(staleDelivered.count)/\(delivered.count)"
                        )
                    }

                    DispatchQueue.main.async { [self] in
                        asyncWorkInFlight = false
                        let action = AccessibilityNotificationPolicy.decide(
                            accessibilityGranted: Permission.granted,
                            authorization: auth,
                            sentInSession: sentInSession || schedulingInFlight,
                            requestedAuthorization: requestedAuthorization
                        )
                        handleDecision(
                            action,
                            stalePendingIDs: stalePending,
                            staleDeliveredIDs: staleDelivered,
                            bannersVisible: bannersVisible
                        )
                    }
                }
            }
        }
    }

    private func handleDecision(
        _ action: AccessibilityNotificationPolicy.Action,
        stalePendingIDs: [String],
        staleDeliveredIDs: [String],
        bannersVisible: Bool
    ) {
        if !reportedDenied || action != .showManualFallback {
            Store.log("notification decision=\(action) id=\(sessionRequestID)")
        }
        switch action {
        case .skipAlreadyGranted:
            writeStatus("already-granted")
            clearAccessibilityNotifications { [self] in shutdown(code: 0) }

        case .showManualFallback:
            if !reportedDenied {
                reportedDenied = true
                writeStatus("denied")
                Store.log("notification permission unavailable or denied; showing manual fallback")
            }

        case .skipDuplicate:
            break

        case .requestAuthorization:
            requestedAuthorization = true
            writeStatus("asking")
            asyncWorkInFlight = true
            Store.log("requesting UserNotifications authorization")
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [self] granted, error in
                DispatchQueue.main.async { [self] in
                    asyncWorkInFlight = false
                    if Permission.granted {
                        writeStatus("already-granted")
                        clearAccessibilityNotifications { [self] in shutdown(code: 0) }
                        return
                    }
                    if let error {
                        let nsError = error as NSError
                        Store.log("notification authorization error [\(nsError.domain) \(nsError.code)]: \(error.localizedDescription)")
                    } else {
                        Store.log("notification authorization response: granted=\(granted)")
                    }
                    guard granted, error == nil else {
                        reportedDenied = true
                        writeStatus(error == nil ? "denied" : "failed")
                        return
                    }
                    evaluateAndNotify()
                }
            }

        case .sendNotification:
            postNotification(
                stalePendingIDs: stalePendingIDs,
                staleDeliveredIDs: staleDeliveredIDs,
                bannersVisible: bannersVisible
            )
        }
    }

    private func postNotification(
        stalePendingIDs: [String],
        staleDeliveredIDs: [String],
        bannersVisible: Bool
    ) {
        guard !sentInSession, !schedulingInFlight, !Permission.granted else { return }
        schedulingInFlight = true
        asyncWorkInFlight = true

        let center = UNUserNotificationCenter.current()
        if !stalePendingIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stalePendingIDs)
        }
        if !staleDeliveredIDs.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: staleDeliveredIDs)
        }

        Store.log("notification cleanup pending=\(stalePendingIDs.count) delivered=\(staleDeliveredIDs.count)")
        let delay: TimeInterval = (stalePendingIDs.isEmpty && staleDeliveredIDs.isEmpty) ? 0 : 0.08
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            guard !Permission.granted else {
                schedulingInFlight = false
                asyncWorkInFlight = false
                writeStatus("already-granted")
                clearAccessibilityNotifications { [self] in shutdown(code: 0) }
                return
            }

            let content = UNMutableNotificationContent()
            content.title = AccessibilityNotificationPolicy.title
            content.body = AccessibilityNotificationPolicy.body
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: sessionRequestID,
                content: content,
                trigger: nil
            )

            Store.log("notification scheduling id=\(sessionRequestID)")
            center.add(request) { [self] error in
                if let error {
                    let nsError = error as NSError
                    DispatchQueue.main.async { [self] in
                        schedulingInFlight = false
                        asyncWorkInFlight = false
                        Store.log("failed to schedule Accessibility notification [\(nsError.domain) \(nsError.code)]: \(error.localizedDescription)")
                        writeStatus("failed")
                    }
                    return
                }

                DispatchQueue.main.async { [self] in
                    schedulingInFlight = false
                    asyncWorkInFlight = false
                    sentInSession = true
                    reportedDenied = false
                    if !handlingClick { writeStatus(bannersVisible ? "sent" : "sent-quiet") }
                    // A successful add only acknowledges scheduling. Record retention separately
                    // after the banner expires, without re-posting a dismissed notification.
                    let id = sessionRequestID
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                        center.getDeliveredNotifications { records in
                            let retained = records.contains { $0.request.identifier == id }
                            Store.log("notification history after 15s id=\(id) retained=\(retained)")
                        }
                    }
                }

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
                    center.getPendingNotificationRequests { pending in
                        center.getDeliveredNotifications { delivered in
                            let inPending = pending.contains { $0.identifier == self.sessionRequestID }
                            let inDelivered = delivered.contains { $0.request.identifier == self.sessionRequestID }
                            Store.log(
                                "scheduled Accessibility notification id=\(self.sessionRequestID) " +
                                "(inPending=\(inPending), inDelivered=\(inDelivered), bannersVisible=\(bannersVisible))"
                            )
                        }
                    }
                }
            }
        }
    }

    private static func mapAuthorization(_ settings: UNNotificationSettings) -> AccessibilityNotificationPolicy.Authorization {
        switch settings.authorizationStatus {
        case .notDetermined:
            return .notDetermined
        case .authorized, .provisional:
            if settings.alertSetting == .disabled, settings.notificationCenterSetting == .disabled {
                return .denied
            }
            return .authorized
        case .denied:
            return .denied
        @unknown default:
            return .denied
        }
    }

    private static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .denied: return "denied"
        case .authorized: return "authorized"
        case .provisional: return "provisional"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }

    private static func describe(_ setting: UNNotificationSetting) -> String {
        switch setting {
        case .notSupported: return "notSupported"
        case .disabled: return "disabled"
        case .enabled: return "enabled"
        @unknown default: return "unknown(\(setting.rawValue))"
        }
    }

    private static func describe(_ style: UNAlertStyle) -> String {
        switch style {
        case .none: return "none"
        case .banner: return "banner"
        case .alert: return "alert"
        @unknown default: return "unknown(\(style.rawValue))"
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        Store.log("notification foreground id=\(notification.request.identifier)")
        if AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier(notification.request.identifier) {
            completionHandler([.banner, .list, .sound])
        } else {
            completionHandler([])
        }
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let shouldOpen = AccessibilityNotificationPolicy.shouldOpenSettings(
            notificationIdentifier: response.notification.request.identifier,
            actionIdentifier: response.actionIdentifier,
            defaultActionIdentifier: UNNotificationDefaultActionIdentifier
        )
        Store.log("notification response id=\(response.notification.request.identifier) open=\(shouldOpen)")
        if shouldOpen {
            handlingClick = true
            switch Self.openAccessibilitySettings() {
            case .openedAccessibility:
                writeStatus("clicked")
            case .openedPrivacySecurityFallback:
                writeStatus("clicked-fallback")
            }
        }
        completionHandler()

        switch mode {
        case .launchActivation:
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { exit(0) }
        case .setupWatch(_, let callerPID):
            let callerRunning = callerPID.map { Self.isProcessAlive($0) } ?? false
            if !callerRunning {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in shutdown(code: 0) }
            }
        }
    }

    @discardableResult
    static func openAccessibilitySettings() -> NavigationOutcome {
        let targetURL = AccessibilityNotificationPolicy.settingsURL()
        Store.log("notification click target=\(targetURL.absoluteString)")
        if openURLOnMainThread(targetURL) {
            Store.log("notification settings URL accepted")
            if targetURL == AccessibilityNotificationPolicy.privacySecurityRootURL { return .openedPrivacySecurityFallback }
            return .openedAccessibility
        }

        // Direct sub-pane deep link was unsupported; open top-level Privacy & Security instead.
        let fallbackURL = AccessibilityNotificationPolicy.privacySecurityRootURL
        if !openURLOnMainThread(fallbackURL) {
            Commands.run("/usr/bin/open", [fallbackURL.absoluteString])
        }
        Store.log("direct Accessibility deep link unsupported; opened Privacy & Security root (\(fallbackURL.absoluteString))")
        return .openedPrivacySecurityFallback
    }

    private static func openURLOnMainThread(_ url: URL) -> Bool {
        if Thread.isMainThread {
            return NSWorkspace.shared.open(url)
        }
        return DispatchQueue.main.sync { NSWorkspace.shared.open(url) }
    }

    // MARK: Lifecycle & Cleanup

    private func tick() {
        if Permission.granted {
            writeStatus("already-granted")
            clearAccessibilityNotifications { [self] in shutdown(code: 0) }
            return
        }
        guard case .setupWatch(_, let callerPID) = mode, let callerPID else { return }
        let callerAlive = Self.isProcessAlive(callerPID)
        if callerAlive {
            // If notifications were initially denied (or awaiting an earlier prompt) and the user
            // clicks Allow while setup is still running, deliver the notification automatically.
            if reportedDenied, !sentInSession, !schedulingInFlight, !asyncWorkInFlight {
                evaluateAndNotify()
            }
            return
        }
        // Once the CLI exits, only stay alive for post-exit clicks if a notification is active.
        guard sentInSession else { shutdown(code: 0) }
        if callerExitedAt == nil { callerExitedAt = Date() }
        if let exitedAt = callerExitedAt,
           !asyncWorkInFlight,
           !schedulingInFlight,
           !handlingClick,
           Date().timeIntervalSince(exitedAt) >= Self.postExitGraceSeconds {
            shutdown(code: 0)
        }
    }

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [self] in
                clearAccessibilityNotifications { [self] in shutdown(code: 0) }
            }
            source.resume()
            signals.append(source)
        }

        signal(SIGUSR1, SIG_IGN)
        let handoff = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        handoff.setEventHandler { [self] in shutdown(code: 0) }
        handoff.resume()
        signals.append(handoff)
    }

    private func clearAccessibilityNotifications(completion: @escaping () -> Void) {
        guard Self.canUseNotifications else { completion(); return }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.getDeliveredNotifications { delivered in
                let pendingIDs = pending.map(\.identifier).filter(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier)
                let deliveredIDs = delivered.map(\.request.identifier).filter(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier)
                if !pendingIDs.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pendingIDs) }
                if !deliveredIDs.isEmpty { center.removeDeliveredNotifications(withIdentifiers: deliveredIDs) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: completion)
            }
        }
    }

    private func writeStatus(_ status: String) {
        guard case .setupWatch(let statusFile, _) = mode, let statusFile else { return }
        Store.log("notification status=\(status) id=\(sessionRequestID)")
        do { try Data(status.utf8).write(to: statusFile, options: .atomic) }
        catch { Store.log("notification status write failed: \(error.localizedDescription)") }
    }

    private func writePIDFile() {
        try? Data("\(getpid())".utf8).write(to: Self.pidFile, options: .atomic)
    }

    private func removePIDFileIfOurs() {
        guard let raw = try? String(contentsOf: Self.pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              pid_t(raw) == getpid() else { return }
        Store.remove(Self.pidFile)
    }

    private func shutdown(code: Int32) -> Never {
        Store.log("notification watcher exit id=\(sessionRequestID) code=\(code)")
        timer?.invalidate()
        removePIDFileIfOurs()
        exit(code)
    }

    private static func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    final class ClickOnlyDelegate: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(
            _: UNUserNotificationCenter,
            willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
        ) {
            if AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier(notification.request.identifier) {
                completionHandler([.banner, .list, .sound])
            } else {
                completionHandler([])
            }
        }

        func userNotificationCenter(
            _: UNUserNotificationCenter,
            didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping () -> Void
        ) {
            if AccessibilityNotificationPolicy.shouldOpenSettings(
                notificationIdentifier: response.notification.request.identifier,
                actionIdentifier: response.actionIdentifier,
                defaultActionIdentifier: UNNotificationDefaultActionIdentifier
            ) {
                AccessibilityNotifier.openAccessibilitySettings()
            }
            completionHandler()
        }
    }
}
