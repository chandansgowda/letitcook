import AppKit
import LetItCookCore
import UserNotifications

/// Delivers the Accessibility permission notification inside LetItCook.app and handles
/// clicks both while `letitcook setup` is running and if clicked after the CLI exits.
final class AccessibilityNotifier: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    enum Mode {
        case setupWatch(statusFile: URL?, callerPID: pid_t?)
        case launchActivation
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
    private var sentInSession = false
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
        stopExisting(cleanNotifications: false)
        let statusFile = FileManager.default.temporaryDirectory.appending(path: "letitcook-notify-status-\(UUID().uuidString)")
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else {
            try? Data("denied".utf8).write(to: statusFile, options: .atomic)
            return statusFile
        }
        Commands.run("/usr/bin/open", [
            "-n", "-g", "-a", app.path, "--args",
            "__notify", "--status", statusFile.path, "--caller", "\(getpid())",
        ])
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
        kill(pid, cleanNotifications ? SIGTERM : SIGUSR1)
        for _ in 0..<20 {
            if kill(pid, 0) != 0 { break }
            usleep(20_000)
        }
    }

    static func runSetupWatch(statusPath: String?, callerPID: pid_t?) -> Never {
        let statusURL = statusPath.map { URL(filePath: $0) }
        guard canUseNotifications else {
            if let statusURL { try? Data("denied".utf8).write(to: statusURL, options: .atomic) }
            exit(0)
        }
        let notifier = AccessibilityNotifier(mode: .setupWatch(statusFile: statusURL, callerPID: callerPID))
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

        let center = UNUserNotificationCenter.current()
        asyncWorkInFlight = true
        center.getNotificationSettings { [self] settings in
            center.getDeliveredNotifications { delivered in
                center.getPendingNotificationRequests { pending in
                    let auth = Self.mapAuthorization(settings)
                    let activeIDs = Set(delivered.map(\.request.identifier) + pending.map(\.identifier))
                    DispatchQueue.main.async { [self] in
                        asyncWorkInFlight = false
                        let action = AccessibilityNotificationPolicy.decide(
                            accessibilityGranted: Permission.granted,
                            authorization: auth,
                            sentInSession: sentInSession,
                            activeNotificationIDs: activeIDs
                        )
                        handleDecision(action)
                    }
                }
            }
        }
    }

    private func handleDecision(_ action: AccessibilityNotificationPolicy.Action) {
        switch action {
        case .skipAlreadyGranted:
            writeStatus("already-granted")
            clearAccessibilityNotifications { [self] in shutdown(code: 0) }

        case .showManualFallback:
            if !reportedDenied {
                reportedDenied = true
                writeStatus("denied")
                Store.log("notification permission unavailable or denied; using manual fallback")
            }

        case .skipDuplicate:
            sentInSession = true
            writeStatus("already-shown")

        case .requestAuthorization:
            writeStatus("asking")
            asyncWorkInFlight = true
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [self] granted, error in
                DispatchQueue.main.async { [self] in
                    asyncWorkInFlight = false
                    if Permission.granted {
                        writeStatus("already-granted")
                        clearAccessibilityNotifications { [self] in shutdown(code: 0) }
                        return
                    }
                    if let error {
                        Store.log("notification permission error: \(error.localizedDescription)")
                    }
                    guard granted, error == nil else {
                        writeStatus("denied")
                        Store.log("notification permission denied by user")
                        shutdown(code: 0)
                    }
                    // Re-evaluate active notifications before posting to avoid duplicates.
                    evaluateAndNotify()
                }
            }

        case .sendNotification:
            postNotification()
        }
    }

    private func postNotification() {
        guard !sentInSession, !Permission.granted else { return }
        sentInSession = true
        asyncWorkInFlight = true

        let content = UNMutableNotificationContent()
        content.title = AccessibilityNotificationPolicy.title
        content.body = AccessibilityNotificationPolicy.body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: AccessibilityNotificationPolicy.identifier,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { [self] error in
            DispatchQueue.main.async { [self] in
                asyncWorkInFlight = false
                if let error {
                    Store.log("failed to deliver Accessibility notification: \(error.localizedDescription)")
                    writeStatus("denied")
                    shutdown(code: 0)
                } else {
                    Store.log("delivered Accessibility permission notification")
                    writeStatus("sent")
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

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if notification.request.identifier == AccessibilityNotificationPolicy.identifier {
            completionHandler([.banner, .list, .sound])
        } else {
            completionHandler([])
        }
    }

    enum NavigationOutcome {
        case openedAccessibility
        case openedPrivacySecurityFallback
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
        if openURLOnMainThread(targetURL) {
            Store.log("opened Accessibility settings (\(targetURL.absoluteString)) from notification click")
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
            if reportedDenied, !sentInSession, !asyncWorkInFlight {
                evaluateAndNotify()
            }
            return
        }
        // Once the CLI exits, only stay alive for post-exit clicks if a notification is active.
        guard sentInSession else { shutdown(code: 0) }
        if callerExitedAt == nil { callerExitedAt = Date() }
        if let exitedAt = callerExitedAt,
           !asyncWorkInFlight,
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
        let ids = [AccessibilityNotificationPolicy.identifier]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: completion)
    }

    private func writeStatus(_ status: String) {
        guard case .setupWatch(let statusFile, _) = mode, let statusFile else { return }
        try? Data(status.utf8).write(to: statusFile, options: .atomic)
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
            if notification.request.identifier == AccessibilityNotificationPolicy.identifier {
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
