import XCTest
@testable import LetItCookCore

final class InputPolicyTests: XCTestCase {
    func testHardwareIsBlocked() {
        XCTAssertEqual(InputPolicy.verdict(sourcePID: 0, sourcePath: nil), .block)
        XCTAssertEqual(InputPolicy.verdict(sourcePID: -1, sourcePath: nil), .block)
    }

    func testProgramsPass() {
        for path in ["/Applications/Claude.app/Contents/MacOS/Claude", "/opt/homebrew/bin/node", "/usr/bin/osascript"] {
            XCTAssertEqual(InputPolicy.verdict(sourcePID: 42, sourcePath: path), .pass, path)
        }
        XCTAssertEqual(InputPolicy.verdict(sourcePID: 42, sourcePath: nil), .pass)
    }

    func testRemappersAreBlocked() {
        let paths = [
            "/Library/Application Support/Logitech.localized/LogiOptionsPlus/logioptionsplus_agent.app/Contents/MacOS/logioptionsplus_agent",
            "/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_grabber",
            "/Applications/BetterTouchTool.app/Contents/MacOS/BetterTouchTool",
        ]
        for path in paths { XCTAssertEqual(InputPolicy.verdict(sourcePID: 42, sourcePath: path), .block, path) }
    }

    func testOnlyThePowerButtonGetsThrough() {
        let volumeUp = 0 << 16 | 0xA00, mute = 7 << 16 | 0xA00, brightnessDown = 3 << 16 | 0xA00, power = 6 << 16 | 0xA00
        for key in [volumeUp, mute, brightnessDown] { XCTAssertFalse(InputPolicy.isPowerButton(subtype: 8, data1: key)) }
        XCTAssertTrue(InputPolicy.isPowerButton(subtype: 8, data1: power))
        XCTAssertTrue(InputPolicy.isPowerButton(subtype: 1, data1: 0))
        XCTAssertFalse(InputPolicy.isPowerButton(subtype: 7, data1: 0))
    }

    func testPinKeys() {
        XCTAssertEqual(PinKey(keyCode: 37), .appleLock)
        let topRow: [Int64] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
        let keypad: [Int64] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        for (n, code) in topRow.enumerated() { XCTAssertEqual(PinKey(keyCode: code), .digit(n)) }
        for (n, code) in keypad.enumerated() { XCTAssertEqual(PinKey(keyCode: code), .digit(n)) }
        XCTAssertEqual(PinKey(keyCode: 51), .delete)
        XCTAssertEqual(PinKey(keyCode: 53), .cancel)
        XCTAssertNil(PinKey(keyCode: 0))
    }
}

final class PinTests: XCTestCase {
    func testValidation() {
        XCTAssertTrue(PinRecord.isValid("0420"))
        for bad in ["", "123", "12345", "12a4", "١٢٣٤", " 123"] { XCTAssertFalse(PinRecord.isValid(bad), bad) }
    }

    func testMatchesOnlyTheRightPinAndSurvivesStorage() throws {
        let record = try XCTUnwrap(PinRecord(pin: "0420", rounds: 1000))
        let stored = try JSONDecoder().decode(PinRecord.self, from: JSONEncoder().encode(record))
        XCTAssertTrue(stored.matches("0420"))
        XCTAssertFalse(stored.matches("0421"))
        XCTAssertFalse(stored.matches(""))
        XCTAssertNotEqual(record.hash, PinRecord(pin: "0420", rounds: 1000)?.hash)
    }

    func testDelaysGrowThenHandOver() {
        var attempts = PinAttempts()
        let now = Date(timeIntervalSince1970: 0)
        for _ in 1...4 { XCTAssertEqual(attempts.recordFailure(at: now), .retry) }
        XCTAssertFalse(attempts.isBlocked(at: now))
        XCTAssertEqual(attempts.recordFailure(at: now), .wait(30))
        XCTAssertTrue(attempts.isBlocked(at: now.addingTimeInterval(29)))
        XCTAssertFalse(attempts.isBlocked(at: now.addingTimeInterval(30)))
        XCTAssertEqual(attempts.recordFailure(at: now), .wait(60))
        for _ in 7...9 { _ = attempts.recordFailure(at: now) }
        XCTAssertEqual(attempts.recordFailure(at: now), .handOverToAppleLock)
    }
}

final class SessionTests: XCTestCase {
    func testSavedSettingsSurviveStorage() throws {
        var session = Session(pid: 7, mode: .pin, since: Date(timeIntervalSince1970: 1000))
        session.brightness = [1: 0.4]
        session.autoBrightness = [1: true]
        session.muted = ["BuiltInSpeakerDevice"]
        session.volumes = ["usb": 0.63]
        XCTAssertEqual(try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session)), session)
    }

    func testPinEntry() {
        var entry = PinEntry()
        XCTAssertNil(entry.press(.digit(1)))
        XCTAssertNil(entry.press(.digit(9)))
        XCTAssertNil(entry.press(.delete))
        XCTAssertNil(entry.press(.digit(2)))
        XCTAssertNil(entry.press(.digit(3)))
        XCTAssertEqual(entry.press(.digit(4)), "1234")
        XCTAssertEqual(entry.digits, "")
        _ = entry.press(.digit(5))
        XCTAssertNil(entry.press(.cancel))
        XCTAssertEqual(entry.digits, "")
        XCTAssertNil(entry.press(.delete))
    }

    func testSecureInputLeak() {
        var g = SecureInputGuard()
        XCTAssertFalse(g.isLeaking(secureInput: false, macKeys: 100, passedKeys: 0))
        XCTAssertFalse(g.isLeaking(secureInput: true, macKeys: 200, passedKeys: 5), "a password field alone is fine")
        XCTAssertFalse(g.isLeaking(secureInput: true, macKeys: 202, passedKeys: 7), "an agent typing is fine")
        XCTAssertTrue(g.isLeaking(secureInput: true, macKeys: 203, passedKeys: 7), "one real key is a leak")
        XCTAssertFalse(g.isLeaking(secureInput: false, macKeys: 300, passedKeys: 7))
        XCTAssertFalse(g.isLeaking(secureInput: true, macKeys: 300, passedKeys: 7), "each password field starts fresh")
    }

    func testSecureInputCountersWrapAround() {
        var g = SecureInputGuard()
        XCTAssertFalse(g.isLeaking(secureInput: true, macKeys: .max, passedKeys: .max))
        XCTAssertFalse(g.isLeaking(secureInput: true, macKeys: 1, passedKeys: 1))
        XCTAssertTrue(g.isLeaking(secureInput: true, macKeys: 2, passedKeys: 1))
    }

    func testCoveredWindows() {
        let screen = [CGRect(x: 0, y: 0, width: 1512, height: 982)], browser = CGRect(x: 0, y: 33, width: 1512, height: 882)
        XCTAssertFalse(WindowCover.isHidden(browser, behind: [], screens: screen))
        XCTAssertFalse(WindowCover.isHidden(browser, behind: [CGRect(x: 0, y: 33, width: 700, height: 882)], screens: screen))
        XCTAssertTrue(WindowCover.isHidden(browser, behind: [browser], screens: screen))
        let halves = [CGRect(x: 0, y: 0, width: 756, height: 982), CGRect(x: 756, y: 0, width: 756, height: 982)]
        XCTAssertTrue(WindowCover.isHidden(browser, behind: halves, screens: screen), "two windows can cover one together")
        XCTAssertTrue(WindowCover.isHidden(browser.offsetBy(dx: 5000, dy: 0), behind: [], screens: screen))
    }
}
