import LetItCookCore
import Foundation

/// A second process that waits for the lock to end. If the lock ends without saying
/// it finished properly, this puts Apple's lock up straight away and takes over.
final class Watchdog {
    private var process: Process?
    private var pipe = Pipe()
    private var finished = false

    func start() {
        pipe = Pipe()
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["__watchdog"]
        child.standardInput = pipe
        child.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if let self, !self.finished { self.start() } }
        }
        do { try child.run() } catch { Store.log("watchdog failed to start: \(error.localizedDescription)") }
        try? pipe.fileHandleForReading.close()
        process = child
    }

    /// Tells the watchdog that unlocking was intended.
    func finish() {
        finished = true
        try? pipe.fileHandleForWriting.write(contentsOf: Data("done".utf8))
        try? pipe.fileHandleForWriting.close()
        process?.waitUntilExit()
    }

    static func run() -> Never {
        for s in [SIGTERM, SIGINT, SIGHUP] { signal(s, SIG_IGN) }
        let message = FileHandle.standardInput.readDataToEndOfFile()
        if message == Data("done".utf8) { exit(0) }
        takeOver()
    }

    /// Keeps the Mac awake, silent and on Apple's lock until its owner unlocks it, so
    /// that a crash doesn't stop the work or bring the sound back in an empty room.
    private static func takeOver() -> Never {
        var session = Store.session
        session?.pid = getpid()
        session?.mode = .appleLock
        if let session { try? Store.save(session) }
        if FileManager.default.fileExists(atPath: Store.lidFile.path) { try? Store.write(Data("\(getpid())".utf8), to: Store.lidFile) }

        let awake = KeepAwake()
        awake.start(display: false)
        while !AppleLock.lockAndConfirm(within: 5) { Store.log("Apple's lock not confirmed yet, trying again") }
        Store.log("lock process ended unexpectedly, Apple's lock took over")
        if let session { Restore.screen(session) }

        // `letitcook stop` sends SIGTERM. The Mac is already on Apple's lock by now.
        let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global()), stopped = Flag()
        stop.setEventHandler { stopped.set(true) }
        stop.resume()
        while AppleLock.isLocked, !stopped.get() { usleep(250_000) }
        if let session { Restore.all(session) }
        Store.log("ended after taking over: \(stopped.get() ? "stopped, Mac left on Apple's lock" : "unlocked with Apple's lock")")
        exit(0)
    }
}

enum Restore {
    static func screen(_ session: Session) {
        Displays.setBlackout(false)
        for (id, value) in session.brightness { Brightness.set(id, value) }
        for (id, on) in session.autoBrightness { Brightness.setAuto(id, on) }
    }

    static func all(_ session: Session) {
        screen(session)
        Sound.restore(session)
        Store.remove(Store.sessionFile)
        Store.remove(Store.lidFile)
    }
}
