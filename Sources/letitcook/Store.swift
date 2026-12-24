import LetItCookCore
import Foundation

/// Files in ~/Library/Application Support/letitcook, readable only by this user.
enum Store {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/letitcook")
    static var pinFile: URL { folder.appending(path: "pin.json") }
    static var sessionFile: URL { folder.appending(path: "session.json") }
    /// Holds the process ID that the lid helper follows. Gone means finished.
    static var lidFile: URL { folder.appending(path: "lid.pid") }
    static var logFile: URL { folder.appending(path: "letitcook.log") }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    static var pin: PinRecord? { (try? Data(contentsOf: pinFile)).flatMap { try? JSONDecoder().decode(PinRecord.self, from: $0) } }
    static func save(_ pin: PinRecord) throws { try write(JSONEncoder().encode(pin), to: pinFile) }

    static var session: Session? { (try? Data(contentsOf: sessionFile)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }
    static func save(_ session: Session) throws { try write(JSONEncoder().encode(session), to: sessionFile) }

    /// The session, only if its process is still ours and running.
    static var running: Session? { session.flatMap { isOurs($0.pid) ? $0 : nil } }

    static func isOurs(_ pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 && String(cString: buffer).hasSuffix("LetItCook.app/Contents/MacOS/letitcook")
    }

    static func log(_ message: String) {
        let line = Data("\(Date().ISO8601Format()) \(message)\n".utf8)
        guard let size = try? FileManager.default.attributesOfItem(atPath: logFile.path)[.size] as? Int, size < 200_000,
              let file = try? FileHandle(forWritingTo: logFile) else { try? write(line, to: logFile); return }
        file.seekToEndOfFile()
        file.write(line)
        try? file.close()
    }
}
