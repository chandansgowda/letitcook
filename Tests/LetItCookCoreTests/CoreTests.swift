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

final class AccessibilityNotificationTests: XCTestCase {
    func testAuthorizationFailureDoesNotPromptEveryTickAndCanRecover() {
        func decision(_ auth: AccessibilityNotificationPolicy.Authorization) -> AccessibilityNotificationPolicy.Action {
            AccessibilityNotificationPolicy.decide(
                accessibilityGranted: false, authorization: auth,
                sentInSession: false, requestedAuthorization: true
            )
        }
        XCTAssertEqual(decision(.notDetermined), .showManualFallback)
        XCTAssertEqual(decision(.denied), .showManualFallback)
        XCTAssertEqual(decision(.authorized), .sendNotification)
    }

    func testPreflightDistinguishesMissingAccessFromHelperFailure() {
        let summary = AccessibilityNotificationPolicy.preflightSummary
        XCTAssertTrue(summary("granted").contains("Input filtering remains unverified"))
        XCTAssertTrue(summary("missing").contains("Event posting unavailable"))
        XCTAssertTrue(summary(nil).contains("Could not check"))
        XCTAssertEqual(summary("unexpected"), summary(nil))
    }

    func testContentAndSettingsURLMatchSpecification() {
        XCTAssertEqual(AccessibilityNotificationPolicy.appName, "LetItCook")
        XCTAssertEqual(AccessibilityNotificationPolicy.title, "LetItCook needs input control")
        for (version, minor) in [(27, 0), (27, 2), (27, 3), (27, 4), (28, 0)] {
            let url = AccessibilityNotificationPolicy.settingsURL(
                macOSMajorVersion: version, macOSMinorVersion: minor
            )
            let root = "x-apple.systempreferences:com.apple.preference.security"
            let expected = version == 27 && minor < 3 ? root : root + "?Privacy_AccessibilityApps"
            XCTAssertEqual(url.absoluteString, expected)
            XCTAssertNotEqual(url.absoluteString, AccessibilityNotificationPolicy.legacySettingsURLString)
            XCTAssertFalse(
                AccessibilityNotificationPolicy.shouldRequestSystemAccessibilityPrompt(macOSMajorVersion: version),
                "must never trigger System & App Protection Override prompt on macOS \(version)"
            )
        }

        // macOS 14–26 use com.apple.preference.security?Privacy_Accessibility.
        for version in [14, 15, 26] {
            XCTAssertEqual(
                AccessibilityNotificationPolicy.settingsURLString(macOSMajorVersion: version),
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )
            XCTAssertEqual(
                AccessibilityNotificationPolicy.settingsURL(macOSMajorVersion: version).absoluteString,
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )
            XCTAssertTrue(
                AccessibilityNotificationPolicy.shouldRequestSystemAccessibilityPrompt(macOSMajorVersion: version)
            )
        }

        XCTAssertEqual(
            AccessibilityNotificationPolicy.privacySecurityRootURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security"
        )
    }

    func testNeverNotifiesWhenAccessibilityAlreadyGranted() {
        for auth: AccessibilityNotificationPolicy.Authorization in [.notDetermined, .authorized, .denied] {
            XCTAssertEqual(
                AccessibilityNotificationPolicy.decide(
                    accessibilityGranted: true,
                    authorization: auth,
                    sentInSession: false
                ),
                .skipAlreadyGranted
            )
        }
    }

    func testRequestsPermissionOnFreshInstall() {
        XCTAssertEqual(
            AccessibilityNotificationPolicy.decide(
                accessibilityGranted: false,
                authorization: .notDetermined,
                sentInSession: false
            ),
            .requestAuthorization
        )
    }

    func testAllowsOneNotificationPerSetupInvocationAndPreventsInSessionDuplicates() {
        // Each new `letitcook setup` invocation starts with sentInSession == false and must
        // schedule one fresh notification, even if an earlier run previously delivered one.
        XCTAssertEqual(
            AccessibilityNotificationPolicy.decide(
                accessibilityGranted: false,
                authorization: .authorized,
                sentInSession: false
            ),
            .sendNotification
        )
        XCTAssertEqual(
            AccessibilityNotificationPolicy.decide(
                accessibilityGranted: false,
                authorization: .authorized,
                sentInSession: true
            ),
            .skipDuplicate,
            "polling in the same setup session must not send duplicate notifications"
        )

        let id1 = AccessibilityNotificationPolicy.makeRequestIdentifier(sessionID: "run-1")
        let id2 = AccessibilityNotificationPolicy.makeRequestIdentifier(sessionID: "run-2")
        XCTAssertNotEqual(id1, id2)
        XCTAssertTrue(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier(id1))
        XCTAssertTrue(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier(id2))
        XCTAssertTrue(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier(AccessibilityNotificationPolicy.identifier))
        XCTAssertFalse(AccessibilityNotificationPolicy.isAccessibilityNotificationIdentifier("other.notification"))
    }

    func testManualFallbackWhenNotificationPermissionIsDenied() {
        XCTAssertEqual(
            AccessibilityNotificationPolicy.decide(
                accessibilityGranted: false,
                authorization: .denied,
                sentInSession: false
            ),
            .showManualFallback
        )
        let earlier = AccessibilityNotificationPolicy.manualFallbackLines(
            macOSMajorVersion: 27, macOSMinorVersion: 2
        ).joined(separator: "\n")
        XCTAssertTrue(earlier.contains("Device Control and Data Access"))
        XCTAssertFalse(earlier.contains("designated assistive apps"))

        let macOS27Fallback = AccessibilityNotificationPolicy.manualFallbackLines(
            macOSMajorVersion: 27, macOSMinorVersion: 3
        ).joined(separator: "\n")
        XCTAssertTrue(macOS27Fallback.contains("designated assistive apps"))
        XCTAssertTrue(macOS27Fallback.contains("checks existing access only"))
        XCTAssertFalse(macOS27Fallback.contains("Enable LetItCook"))

        let legacyFallback = AccessibilityNotificationPolicy.manualFallbackLines(macOSMajorVersion: 15).joined(separator: "\n")
        XCTAssertTrue(legacyFallback.contains("Manual fallback:"))
        XCTAssertTrue(legacyFallback.contains(AccessibilityNotificationPolicy.legacySettingsURLString))
    }

    func testOpensSettingsOnlyWhenNotificationIsClicked() {
        let defaultAction = "com.apple.UNNotificationDefaultActionIdentifier"
        let dismissAction = "com.apple.UNNotificationDismissActionIdentifier"
        let sessionID = AccessibilityNotificationPolicy.makeRequestIdentifier(sessionID: "session-42")

        for validID in [AccessibilityNotificationPolicy.identifier, sessionID] {
            XCTAssertTrue(
                AccessibilityNotificationPolicy.shouldOpenSettings(
                    notificationIdentifier: validID,
                    actionIdentifier: defaultAction,
                    defaultActionIdentifier: defaultAction
                )
            )
            XCTAssertFalse(
                AccessibilityNotificationPolicy.shouldOpenSettings(
                    notificationIdentifier: validID,
                    actionIdentifier: dismissAction,
                    defaultActionIdentifier: defaultAction
                ),
                "dismissing the notification must not open System Settings"
            )
        }
        XCTAssertFalse(
            AccessibilityNotificationPolicy.shouldOpenSettings(
                notificationIdentifier: "other.notification",
                actionIdentifier: defaultAction,
                defaultActionIdentifier: defaultAction
            )
        )
    }

    func testLaunchServicesPostExitActivationDetection() {
        XCTAssertTrue(
            AccessibilityNotificationPolicy.isLaunchServicesActivation(
                arguments: [],
                hasTTY: false,
                parentPID: 1
            )
        )
        XCTAssertTrue(
            AccessibilityNotificationPolicy.isLaunchServicesActivation(
                arguments: ["-psn_0_12345", "-NSDocumentRevisionsDebugMode", "YES"],
                hasTTY: false,
                parentPID: 1
            )
        )
        XCTAssertFalse(
            AccessibilityNotificationPolicy.isLaunchServicesActivation(
                arguments: [],
                hasTTY: true,
                parentPID: 1
            ),
            "interactive terminal invocation must run the normal CLI lock flow"
        )
        XCTAssertFalse(
            AccessibilityNotificationPolicy.isLaunchServicesActivation(
                arguments: [],
                hasTTY: false,
                parentPID: 500
            ),
            "child processes spawned by shells or scripts must run the normal CLI flow"
        )
        for cliArgs in [["--yes"], ["setup"], ["status"], ["stop"], ["--apple-lock"], ["__check"]] {
            XCTAssertFalse(
                AccessibilityNotificationPolicy.isLaunchServicesActivation(
                    arguments: cliArgs,
                    hasTTY: false,
                    parentPID: 1
                ),
                "explicit CLI arguments \(cliArgs) must not be treated as a notification click launch"
            )
        }
    }
}
