import AppKit
import LetItCookCore

let args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
func reply(_ text: String) { if let path = option("--reply") { try? text.write(toFile: path, atomically: true, encoding: .utf8) } }

/// NSApplication only holds its delegate weakly, so something else has to keep it.
var appDelegate: NSApplicationDelegate?

func runApp(_ delegate: NSApplicationDelegate) -> Never {
    appDelegate = delegate
    let app = LockApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
    exit(0)
}

/// The command is a link into LetItCook.app. Start again from the real path, so that the
/// program knows which app it belongs to.
if Bundle.main.bundleURL.pathExtension != "app", let link = Bundle.main.executablePath {
    let real = URL(filePath: link).resolvingSymlinksInPath().path
    if real != link, real.contains(".app/Contents/MacOS/") {
        var argv: [UnsafeMutablePointer<CChar>?] = ([real] + args).map { strdup($0) }
        argv.append(nil)
        execv(real, argv)
    }
}

let hasTTY = isatty(STDIN_FILENO) == 1 || isatty(STDOUT_FILENO) == 1 || isatty(STDERR_FILENO) == 1
if AccessibilityNotificationPolicy.isLaunchServicesActivation(arguments: args, hasTTY: hasTTY, parentPID: getppid()) {
    AccessibilityNotifier.runLaunchActivation()
}

switch args.first {
// Internal: started by the commands below, never by hand.
case "__lock":
    guard let path = option("--reply"), let mode = Session.Mode(rawValue: option("--mode") ?? "") else { exit(64) }
    runApp(LockSession(mode: mode, reply: URL(filePath: path), trialSeconds: option("--trial").flatMap(Double.init),
                       terminal: option("--terminal").flatMap { pid_t($0) }.flatMap { NSRunningApplication(processIdentifier: $0) }))
case "__watchdog": Watchdog.run()
case "__check": reply(Permission.granted ? "granted" : "missing")
case "__request": Permission.request(); reply("asked")
case "__notify":
    AccessibilityNotifier.runSetupWatch(statusPath: option("--status"), callerPID: option("--caller").flatMap(pid_t.init))
#if PROBE
case "__probe":
    let path = option("--log") ?? "/dev/stdout"
    FileManager.default.createFile(atPath: path, contents: nil)
    runApp(Probe(seconds: Double(option("--seconds") ?? "") ?? 60, log: FileHandle(forWritingAtPath: path)!))
case "__post":
    postAsAgent(x: Double(option("--x") ?? "") ?? 0, y: Double(option("--y") ?? "") ?? 0, text: option("--text") ?? "")
case "__touchid":
    // Shows the real PIN screen for a few seconds to see whether Touch ID starts.
    LockApplication.shared.setActivationPolicy(.accessory)
    let screen = PinScreen()
    screen.onTouchID = { reply("matched"); exit(0) }
    DispatchQueue.main.async { screen.show() }
    DispatchQueue.main.asyncAfter(deadline: .now() + (option("--seconds").flatMap(Double.init) ?? 3)) { screen.hide(); reply("no finger, no error"); exit(0) }
    NSApplication.shared.run()
case "__uncover":
    let app = option("--terminal").flatMap { pid_t($0) }.flatMap { NSRunningApplication(processIdentifier: $0) }
    let before = Browsers.latest()
    if args.contains("--look") { print("browser: \(before?.app.localizedName ?? "none"), out of sight: \(before?.hidden as Any)"); break }
    let undo = Browsers.uncover(terminal: app)
    print("out of sight before: \(before?.hidden as Any), terminal hidden: \(app?.isHidden as Any), out of sight after: \(Browsers.latest()?.hidden as Any)")
    undo?()
case "__countdown": Commands.countDown(from: 5); print("LOCKS NOW")
case "__sound":
    var session = Session(pid: getpid(), mode: .pin, since: Date())
    Sound.plan(into: &session)
    print("to mute:", session.muted, "to turn down:", session.volumes)
    Sound.silence(session)
    var during = Session(pid: getpid(), mode: .pin, since: Date())
    Sound.plan(into: &during)
    print("still audible:", during.muted, during.volumes)
    Sound.restore(session)
    var after = Session(pid: getpid(), mode: .pin, since: Date())
    Sound.plan(into: &after)
    print("restored exactly:", after.muted == session.muted && after.volumes == session.volumes)
case "__lidscript": print(Commands.lidScript)
case "__snapshot":
    // The picture in the README, drawn by the real PIN screen.
    // Without the Touch ID symbol, which only draws while it is reading.
    let view = PinView(frame: NSRect(x: 0, y: 0, width: 900, height: 420), touchID: nil)
    view.update(filled: 2, message: option("--text") ?? "Enter PIN")
    view.layoutSubtreeIfNeeded()
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    try! image.representation(using: .png, properties: [:])!.write(to: URL(filePath: option("--log")!))
#endif

case "setup": Commands.setup()
case "status": Commands.status()
case "stop": Commands.stop()
case "help", "--help", "-h": print(Commands.help)
case "--version": print(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")
default:
    let known = ["--apple-lock", "--lid", "--yes"]
    if let bad = args.first(where: { !known.contains($0) }) { Commands.quit("Unknown option: \(bad)\n\n\(Commands.help)") }
    Commands.lock(apple: args.contains("--apple-lock"), lid: args.contains("--lid"), yes: args.contains("--yes"))
}
