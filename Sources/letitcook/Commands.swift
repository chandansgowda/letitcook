import AppKit
import LetItCookCore
import Network

enum Commands {
    static let help = """
    letitcook: leave your Mac working, locked and dark.

      letitcook                Lock with your PIN. Agents can still click and type.
      letitcook --apple-lock   Lock with Apple's lock screen instead. Agents can't click in apps.
      letitcook --lid          Keep running with the lid closed. Uses Apple's lock, asks for sudo.
      letitcook setup          Set the PIN and grant the permission it needs.
      letitcook status         Show what's on right now.
      letitcook stop           Stop, and leave the Mac on Apple's lock.

      --yes                    Lock at once, without the countdown.
    """

    // MARK: letitcook

    static func lock(apple: Bool, lid: Bool, yes: Bool, trial: Int? = nil) {
        if let running = Store.running { quit("Already on since \(time(running.since)). Run `letitcook stop` to end it.") }
        let apple = apple || lid
        if !apple {
            guard Store.pin != nil else { quit("No PIN yet. Run `letitcook setup` first, or use `letitcook --apple-lock`.") }
            guard ask("__check") == "granted" else {
                quit("macOS hasn't given LetItCook the Accessibility permission. This also happens after an update.\nRun `letitcook setup`, or use `letitcook --apple-lock`.")
            }
        }
        let onBattery = trial == nil && checks()
        if lid { startLidHelper() }
        if !yes { countDown(from: onBattery ? 5 : 3) }

        var arguments = ["__lock", "--mode", apple ? "appleLock" : "pin"]
        if let trial { arguments += ["--trial", String(trial)] }
        if let terminal = Browsers.terminal() { arguments += ["--terminal", String(terminal.processIdentifier)] }
        let result = ask(arguments)
        guard result == "locked" else {
            Store.remove(Store.lidFile)
            quit(explain(result))
        }
        if lid, let pid = Store.session?.pid { try? Store.write(Data("\(pid)".utf8), to: Store.lidFile) }
        print(apple ? "Locked with Apple's lock. Unlock as usual when you're back." : "Locked. Press any key, then use Touch ID or your PIN.")
    }

    private static func explain(_ result: String?) -> String {
        switch result {
        case "permission": "Not locked: macOS refused the Accessibility permission. Run `letitcook setup`."
        case "no-pin": "Not locked: no PIN yet. Run `letitcook setup`."
        case "already-running": "Already locked."
        case "apple-lock": "Not locked: Apple's lock didn't come on. Settings were put back."
        case "storage": "Not locked: couldn't write to \(Store.folder.path)."
        default: "Not locked: LetItCook didn't start. See \(Store.logFile.path)."
        }
    }

    /// Prints anything worth knowing before leaving. Returns true on battery.
    private static func checks() -> Bool {
        let battery = Power.batteryPercentWhenUnplugged
        if let battery { print("! On battery at \(battery)%. When it runs out, everything stops.") }
        if !online() { print("! No internet connection, so you won't reach this Mac from your phone.") }
        if run("/usr/bin/pgrep", ["-x", "claude"]).isEmpty { print("! No Claude Code session is running.") }
        return battery != nil
    }

    /// Goes ahead by itself. Return skips the wait; N or Ctrl-C cancels.
    static func countDown(from seconds: Int) {
        let canType = isatty(0) == 1
        for n in stride(from: seconds, to: 0, by: -1) {
            print("\rLocking in \(n)…  \(canType ? "Return: now, N then Return: cancel " : "")", terminator: "")
            fflush(stdout)
            guard canType else { sleep(1); continue }
            var input = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
            if poll(&input, 1, 1000) > 0 {
                if readLine()?.lowercased().hasPrefix("n") == true { quit("Not locked.") }
                break
            }
        }
        print("\r\u{1B}[K", terminator: "")
    }

    private static func online() -> Bool {
        let monitor = NWPathMonitor(), done = DispatchSemaphore(value: 0)
        var ok = false
        monitor.pathUpdateHandler = { ok = $0.status == .satisfied; done.signal() }
        monitor.start(queue: .global())
        _ = done.wait(timeout: .now() + 2)
        monitor.cancel()
        return ok
    }

    // MARK: Lid

    /// Runs as root, but only through /bin/sh and Apple's own tools, so nothing of ours
    /// gets admin rights. It ends by itself when the process in the file is gone.
    static let lidScript = """
    trap '' HUP INT
    trap 'pmset -a disablesleep 0' EXIT
    trap 'exit 0' TERM
    pmset -a disablesleep 1
    while p=$(cat "$1" 2>/dev/null) && kill -0 "$p" 2>/dev/null; do
      b=$(pmset -g batt)
      case "$b" in *"Battery Power"*)
        n=$(printf '%s' "$b" | grep -Eo '[0-9]+%' | head -1 | tr -d '%')
        [ "${n:-100}" -lt 15 ] && exit 0 ;;
      esac
      sleep 2
    done
    """

    private static func startLidHelper() {
        print("Staying awake with the lid closed needs your Mac password.")
        try? Store.write(Data("\(getpid())".utf8), to: Store.lidFile)
        // sudo only starts the helper and leaves. nohup keeps it going if the terminal closes.
        let launch = #"nohup /bin/sh -c "$1" letitcook-lid "$2" </dev/null >/dev/null 2>&1 &"#
        guard runInTerminal(["/usr/bin/sudo", "/bin/sh", "-c", launch, "sh", lidScript, Store.lidFile.path]) == 0 else {
            Store.remove(Store.lidFile)
            quit("Not locked: that needs an administrator password.")
        }
        for _ in 0..<30 { if Power.lidSleepDisabled { return }; usleep(100_000) }
        Store.remove(Store.lidFile)
        quit("Not locked: couldn't turn off lid sleep.")
    }

    /// Unlike Process, this leaves the terminal with the child so sudo can ask for a password.
    private static func runInTerminal(_ command: [String]) -> Int32 {
        var argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) }
        argv.append(nil)
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0, status: Int32 = 0
        guard posix_spawn(&pid, command[0], nil, nil, argv, environ) == 0 else { return -1 }
        while waitpid(pid, &status, 0) == -1, errno == EINTR {}
        return status
    }

    // MARK: setup

    static func setup() {
        guard isatty(0) == 1 else { quit("Run `letitcook setup` in a terminal window.") }
        if Store.running != nil { quit("It's on right now. Unlock or stop it first.") }

        let hasPin = Store.pin != nil
        print(hasPin ? "1. Type a new 4-digit PIN, or press Return to keep the one you have." : "1. Choose a 4-digit PIN.")
        while true {
            let first = secret("   PIN: ")
            if hasPin, first.isEmpty { break }
            guard PinRecord.isValid(first) else { print("   Use exactly 4 digits."); continue }
            guard secret("   Again: ") == first else { print("   Those didn't match."); continue }
            guard let record = PinRecord(pin: first), (try? Store.save(record)) != nil else { quit("Couldn't save the PIN.") }
            print("   Saved.")
            break
        }
        print("")

        print("2. Allow LetItCook to block the keyboard and mouse.")
        guard let initialStatus = ask("__check") else {
            quit("LetItCook.app did not respond to the permission check. Check the app path and signature.")
        }
        if initialStatus != "granted" {
            print("   Checking \(Bundle.main.bundleURL.path)")
            if AccessibilityNotificationPolicy.shouldRequestSystemAccessibilityPrompt() {
                _ = ask("__request")
            }

            let statusFile = AccessibilityNotifier.startForSetup()
            defer { Store.remove(statusFile) }
            var lastReportedStatus = ""
            var printedFallback = false

            func showFallback() {
                guard !printedFallback else { return }
                printedFallback = true
                for line in AccessibilityNotificationPolicy.manualFallbackLines() { print(line) }
            }

            func reportNotificationStatus() {
                guard let status = AccessibilityNotifier.readStatus(from: statusFile), status != lastReportedStatus else { return }
                switch status {
                case "sent":
                    lastReportedStatus = status
                    print("   macOS accepted the notification request: \"\(AccessibilityNotificationPolicy.title)\".")
                case "sent-quiet":
                    lastReportedStatus = status
                    print("   macOS accepted the notification request. Check Notification Center (banners are off).")
                    showFallback()
                case "denied":
                    lastReportedStatus = status
                    print("   Notifications are disabled for LetItCook.")
                    showFallback()
                case "invalid-signature":
                    lastReportedStatus = status
                    print("   Invalid LetItCook.app signature. Rebuild with ./build.sh or reinstall a trusted copy.")
                    showFallback()
                case "failed":
                    lastReportedStatus = status
                    print("   Couldn't display the LetItCook notification (see \(Store.logFile.path)).")
                    showFallback()
                case "clicked":
                    lastReportedStatus = status
                    print("   Requested Privacy & Security → Accessibility. If only Privacy & Security opens, select Accessibility.")
                case "clicked-fallback":
                    lastReportedStatus = status
                    showFallback()
                default:
                    break
                }
            }

            for _ in 0..<8 {
                if let status = AccessibilityNotifier.readStatus(from: statusFile), status != "asking" { break }
                usleep(100_000)
            }

            reportNotificationStatus()
            if AccessibilityNotificationPolicy.shouldRequestSystemAccessibilityPrompt() {
                print("   Switch on LetItCook in System Settings > Privacy & Security > Accessibility.")
            } else {
                showFallback()
            }
            print("   Waiting…  Ctrl-C to stop ")
            while ask("__check") != "granted" {
                for _ in 0..<4 {
                    reportNotificationStatus()
                    usleep(500_000)
                }
            }
            AccessibilityNotifier.stopExisting(cleanNotifications: true)
        } else {
            AccessibilityNotifier.stopExisting(cleanNotifications: true)
        }
        print("   \(AccessibilityNotificationPolicy.preflightSummary("granted"))\n")

        print("3. Try it for 30 seconds? It unlocks by itself, or with your PIN. [Y/n] ", terminator: "")
        guard readLine()?.lowercased().hasPrefix("n") == false else { print("\nAll set. Run `letitcook` when you leave."); return }
        lock(apple: false, lid: false, yes: false, trial: 30)
    }

    private static func secret(_ prompt: String) -> String {
        var buffer = [CChar](repeating: 0, count: 64)
        return readpassphrase(prompt, &buffer, buffer.count, 0) == nil ? "" : String(cString: buffer)
    }

    // MARK: status and stop

    static func status() {
        if let s = Store.running {
            print("Status:       on since \(time(s.since)), \(s.mode == .pin ? "PIN lock" : "Apple's lock")")
        } else {
            print("Status:       off")
            if Store.session != nil { print("              Last time ended badly. `letitcook stop` puts your settings back.") }
        }
        print("Apple's lock: \(AppleLock.isLocked ? "on" : "off")")
        print("Power:        \(Power.batteryPercentWhenUnplugged.map { "battery, \($0)%" } ?? "plugged in")")
        print("Lid closed:   \(Power.lidSleepDisabled ? "keeps running" : "sleeps")")
        if Power.lidSleepDisabled, Store.running == nil { print("              Left over from before? Fix with: sudo pmset -a disablesleep 0") }
        print("PIN:          \(Store.pin == nil ? "not set" : "set")")
        print("Permission:   \(AccessibilityNotificationPolicy.preflightSummary(ask("__check")))")
    }

    static func stop() {
        guard let running = Store.running else {
            if let leftover = Store.session { Restore.all(leftover); print("It wasn't running. Put your old settings back.") } else { print("letitcook isn't on.") }
            return
        }
        kill(running.pid, SIGTERM)
        for _ in 0..<120 { if Store.running == nil { print("Ended. The Mac is on Apple's lock."); return }; usleep(100_000) }
        quit("Couldn't confirm Apple's lock, so letitcook is still on.")
    }

    // MARK: Helpers

    /// Starts LetItCook.app through macOS so that the permission belongs to LetItCook and not to
    /// the terminal, then waits for its one-word answer.
    static func ask(_ arguments: String...) -> String? { ask(arguments) }
    static func ask(_ arguments: [String]) -> String? {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else { quit("Run the `letitcook` inside LetItCook.app. Build it with ./build.sh.") }
        let reply = FileManager.default.temporaryDirectory.appending(path: "letitcook-\(UUID().uuidString)")
        defer { Store.remove(reply) }
        run("/usr/bin/open", ["-n", "-g", "-a", app.path, "--args"] + arguments + ["--reply", reply.path])
        for _ in 0..<100 {
            if let text = try? String(contentsOf: reply, encoding: .utf8), !text.isEmpty { return text }
            usleep(100_000)
        }
        return nil
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    static func quit(_ message: String) -> Never { print(message); exit(1) }
}

enum Power {
    static var batteryPercentWhenUnplugged: Int? {
        let text = Commands.run("/usr/bin/pmset", ["-g", "batt"])
        guard text.contains("Battery Power"), let match = text.firstMatch(of: #/(\d+)%/#) else { return nil }
        return Int(match.1)
    }

    static var lidSleepDisabled: Bool {
        Commands.run("/usr/bin/pmset", ["-g"]).contains(#/SleepDisabled\s+1/#)
    }
}

enum Permission {
    /// A quiet event-posting preflight, not a request or proof of AX trust.
    /// Keep the existing lock check independent of AX calls that can prompt on macOS 27.
    static var granted: Bool { CGPreflightPostEventAccess() }

    static func request() {
        // On macOS 27+, AXIsProcessTrustedWithOptions requests System & App Protection Override;
        // never request that permission.
        guard AccessibilityNotificationPolicy.shouldRequestSystemAccessibilityPrompt() else { return }
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
    }
}
