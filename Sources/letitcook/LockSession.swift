import AppKit
import LetItCookCore
import Carbon

/// The locked state itself, from start to unlock. Runs as its own app process so
/// that closing the terminal changes nothing.
final class LockSession: NSObject, NSApplicationDelegate {
    private enum Phase { case black, prompt, appleLock, finished }

    private let mode: Session.Mode, reply: URL, trialSeconds: Double?, terminal: NSRunningApplication?
    private let filter = InputFilter(), awake = KeepAwake(), watchdog = Watchdog(), screen = PinScreen()
    private let passedKeys = Counter()
    private var session: Session, pin: PinRecord?
    private var phase = Phase.black, entry = PinEntry(), attempts = PinAttempts(), secureInput = SecureInputGuard()
    private var checking = false, handingOver = false, lastTouch = Date.distantPast, message = "Enter PIN"
    private var putWindowsBack: (() -> Void)?, seenSystemEvents: Set<String> = []
    private var timers: [Timer] = [], signals: [DispatchSourceSignal] = []

    init(mode: Session.Mode, reply: URL, trialSeconds: Double?, terminal: NSRunningApplication?) {
        self.terminal = terminal
        self.mode = mode
        self.reply = reply
        self.trialSeconds = trialSeconds
        session = Session(pid: getpid(), mode: mode, since: Date())
    }

    // MARK: Starting

    func applicationWillFinishLaunching(_: Notification) {
        AccessibilityNotifier.installClickReceiverIfPossible()
    }

    func applicationDidFinishLaunching(_: Notification) {
        if let old = Store.session {
            if Store.isOurs(old.pid) { fail("already-running") }
            // A crash or restart left settings changed. Undo that first, or we'd save
            // brightness 0 as if it were the normal value.
            Restore.all(old)
        }
        if mode == .pin {
            guard Permission.granted else { fail("permission") }
            pin = Store.pin
            guard pin != nil else { fail("no-pin") }
            for id in Displays.active() {
                guard let value = Brightness.get(id) else { continue }
                session.brightness[id] = value
                session.autoBrightness[id] = Brightness.autoEnabled(id)
            }
        }
        Sound.plan(into: &session)
        do { try Store.save(session) } catch { fail("storage") }

        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [self] in stopRequested() }
            source.resume()
            signals.append(source)
        }
        watchdog.start()
        Sound.silence(session)
        Sound.onDevicesChanged { [self] in
            guard phase != .finished else { return }
            Sound.plan(into: &session)
            try? Store.save(session)
            Sound.silence(session)
        }

        if mode == .pin { startPinLock() } else { startAppleLock() }
        timers.append(.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [self] _ in followAppleLock() })
        answer("locked")
        Store.log("locked, mode \(mode.rawValue)")
    }

    private func startPinLock() {
        filter.onBlocked = { [self] type, event in
            let key = type == .keyDown ? PinKey(keyCode: event.getIntegerValueField(.keyboardEventKeycode)) : nil
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            guard [.keyDown, .leftMouseDown, .rightMouseDown].contains(type), !isRepeat else { return }
            DispatchQueue.main.async { self.touched(key) }
        }
        filter.onPassed = { [self] type, _ in if type == .keyDown { passedKeys.add() } }
        filter.onSystemEvent = { [self] subtype, data in
            // Kept in the log because these codes differ between Macs.
            DispatchQueue.main.async { if self.seenSystemEvents.insert("\(subtype)").inserted { Store.log("let system event through: \(subtype)/\(data)") } }
        }
        screen.onTouchID = { [self] in if phase == .prompt { finish("Touch ID accepted") } }
        guard filter.start() else { undoAndFail("permission") }
        awake.start(display: true)
        goBlack()
        putWindowsBack = Browsers.uncover(terminal: terminal)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [self] _ in
            if phase == .black { goBlack() }
            if phase == .prompt { screen.hide(); screen.show(); refresh() }
        }
        timers.append(.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [self] _ in watchSecureInput() })
        timers.append(.scheduledTimer(withTimeInterval: 1, repeats: true) { [self] _ in everySecond() })
        if let trialSeconds {
            timers.append(.scheduledTimer(withTimeInterval: trialSeconds, repeats: false) { [self] _ in finish("trial ended") })
        }
    }

    private func startAppleLock() {
        awake.start(display: false)
        guard AppleLock.lockAndConfirm(within: 5) else { undoAndFail("apple-lock") }
        phase = .appleLock
        AppleLock.displayOff()
    }

    // MARK: Black screen and PIN prompt

    private func goBlack() {
        phase = .black
        entry = PinEntry()
        Displays.setBlackout(true)
        for id in session.brightness.keys { Brightness.setAuto(id, false); Brightness.set(id, 0) }
        // Only uncover the desktop once the panel is dark.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in if phase == .black { screen.hide() } }
    }

    private func touched(_ key: PinKey?) {
        guard phase == .black || phase == .prompt else { return }
        lastTouch = Date()
        if phase == .black {
            phase = .prompt
            message = "Enter PIN"
            screen.show()
            // Light the panel only once the cover is in front of the desktop.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
                guard phase == .prompt else { return }
                Displays.setBlackout(false)
                for (id, value) in session.brightness { Brightness.set(id, max(value, 0.4)) }
            }
        }
        if key == .appleLock { handOver("asked for the Mac password"); return }
        if let key, !checking, !attempts.isBlocked(at: Date()) {
            message = "Enter PIN"
            if let typed = entry.press(key) { check(typed) }
        }
        refresh()
    }

    private func check(_ typed: String) {
        guard let pin else { return }
        checking = true
        message = "Checking…"
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let ok = pin.matches(typed)
            DispatchQueue.main.async { [self] in
                checking = false
                guard phase == .prompt else { return }
                if ok { finish("PIN accepted"); return }
                Store.log("wrong PIN")
                switch attempts.recordFailure(at: Date()) {
                case .retry, .wait: message = "Wrong PIN. Try again."
                case .handOverToAppleLock: handOver("too many wrong PINs")
                }
                refresh()
            }
        }
    }

    private func refresh() {
        guard phase == .prompt else { return }
        if let until = attempts.blockedUntil, attempts.isBlocked(at: Date()) {
            message = "Too many tries. Wait \(Int(until.timeIntervalSinceNow.rounded(.up))) seconds."
        } else if message.hasPrefix("Too many") {
            message = "Enter PIN"
        }
        screen.update(filled: entry.digits.count, message: message)
    }

    private func everySecond() {
        refresh()
        // macOS can reset display colours by itself, so keep asking for black.
        if phase == .black { Displays.setBlackout(true) }
        if phase == .prompt, !checking, Date().timeIntervalSince(lastTouch) > 10 { goBlack() }
    }

    // MARK: Switching to Apple's lock

    private func watchSecureInput() {
        guard phase == .black || phase == .prompt, !handingOver else { return }
        let leaking = secureInput.isLeaking(
            secureInput: IsSecureEventInputEnabled(),
            macKeys: CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown),
            passedKeys: passedKeys.value)
        if leaking { handOver("typing during password entry") }
    }

    private func handOver(_ reason: String) {
        guard !handingOver, phase != .finished else { return }
        handingOver = true
        Store.log("switching to Apple's lock: \(reason)")
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            let ok = AppleLock.lockAndConfirm(within: 10)
            DispatchQueue.main.async { [self] in
                handingOver = false
                // Not confirmed: the filter stays on, so the Mac is still blocked.
                if !ok { Store.log("Apple's lock was not confirmed, staying on PIN lock") }
            }
        }
    }

    /// Runs whenever Apple's lock appears, whoever asked for it, including a press of
    /// the Touch ID button. Unlocking that proves it's the owner, so we're done.
    private func followAppleLock() {
        guard phase != .finished else { return }
        if AppleLock.isLocked, phase != .appleLock {
            phase = .appleLock
            filter.pause()
            Restore.screen(session)
            screen.hide()
            awake.stop()
            awake.start(display: false)
            Store.log("Apple's lock is on")
        } else if !AppleLock.isLocked, phase == .appleLock {
            finish("unlocked with Apple's lock")
        }
    }

    // MARK: Ending

    /// `letitcook stop` stops everything but never opens the Mac.
    private func stopRequested() {
        guard phase != .finished else { return }
        if AppleLock.lockAndConfirm(within: 10) {
            filter.pause()
            finish("stopped, Mac left on Apple's lock")
        } else {
            Store.log("stop refused: Apple's lock was not confirmed")
        }
    }

    private func finish(_ reason: String) {
        guard phase != .finished else { return }
        phase = .finished
        timers.forEach { $0.invalidate() }
        filter.stop()
        Restore.all(session)
        screen.hide()
        putWindowsBack?()
        awake.stop()
        watchdog.finish()
        Store.log("ended: \(reason)")
        exit(0)
    }

    private func undoAndFail(_ reason: String) -> Never {
        filter.stop()
        Restore.all(session)
        watchdog.finish()
        fail(reason)
    }

    private func answer(_ text: String) { try? Data(text.utf8).write(to: reply, options: .atomic) }
    private func fail(_ reason: String) -> Never { answer(reason); Store.log("did not lock: \(reason)"); exit(1) }
}

final class Counter {
    private let lock = NSLock()
    private var count: UInt32 = 0
    func add() { lock.withLock { count &+= 1 } }
    var value: UInt32 { lock.withLock { count } }
}
