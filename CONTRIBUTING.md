# Contributing to letitcook

Thanks for helping. Bug reports, ideas, docs and code are all welcome.

## Reporting a bug

Please include your Mac model, your macOS version, the output of `letitcook status`, and the end of `~/Library/Application Support/letitcook/letitcook.log`.

If you found a way past the lock, follow [SECURITY.md](SECURITY.md) instead of opening an issue.

## Building

You need macOS 14 or later and a Swift 6 toolchain. Apple's Command Line Tools are enough to build. Running the tests needs Xcode.

```bash
./build.sh            # release build of LetItCook.app
./build.sh debug      # adds test-only commands
swift test            # unit tests
```

macOS treats every build as a new app, so run `letitcook setup` again after building.

## Layout

```
Sources/LetItCookCore/         Rules with no system calls. Everything here is unit tested.
  AccessibilityNotification.swift  notification content, duplicate prevention and click rules
  InputPolicy.swift         which input to block, and which keys work the PIN screen
  Pin.swift                 PIN storage, and the waits after wrong tries
  Session.swift             saved settings, leaked typing, covered windows
Sources/letitcook/             The app and the command.
  Commands.swift            letitcook, setup, status, stop
  AccessibilityNotifier.swift  native macOS Accessibility notification and click handler
  LockSession.swift         the locked state, from start to unlock
  InputFilter.swift         drops real keyboard, mouse and trackpad input
  PinScreen.swift           the PIN screen and Touch ID
  Watchdog.swift            takes over with Apple's lock after a crash
  Browsers.swift            keeps the browser in view
  Screen, Sound, KeepAwake, Store
  Probe.swift               test-only, never in release builds
scripts/probe/            Checks browsers and simulators while locked
scripts/lock-test.sh      Locks and crashes it on GitHub's Macs, on every change
scripts/make_icon.swift   Draws the icon
Formula/letitcook.rb           Homebrew formula. Releases live in chandansgowda/homebrew-tap
```

## Two rules

1. **When unsure, lock.** If something fails while locked, the Mac must end up on Apple's lock, never open.
2. **Test-only commands stay behind `#if PROBE`.** One of them posts clicks. In a release build, any program could use it to borrow letitcook's permission. CI checks for this.

## Testing the lock itself

Unit tests can't press real keys. If you change the filter, the screen or the PIN screen, also run this. It locks your Mac for 48 seconds and always unlocks by itself.

```bash
./build.sh debug
node scripts/probe/probe.mjs /tmp/letitcook-probe --seconds 48
```

Keep tapping letters while the screen is dark. It needs Google Chrome, and it needs the Accessibility permission for the debug build. Without an Android emulator and iOS simulators, add `--targets chrome`.

### Checking input access on macOS 27.3 and later

[Apple documents the split](https://support.apple.com/en-us/148830) between designated assistive technologies and other apps. The local ad-hoc build has no assistive-technology entitlement. Changing the signing certificate or adding an Info.plist description alone does not confer the designation. Check eligibility with Apple before pursuing [managed capabilities](https://developer.apple.com/help/account/reference/provisioning-with-managed-capabilities).

Run the exact bundle you built when comparing it with Homebrew. These commands inspect its identity and run the existing non-prompting preflight.

```sh
app=.build/release/LetItCook.app
codesign -d -r- "$app"
codesign -d --entitlements - "$app"
"$app/Contents/MacOS/letitcook" status
```

The macOS 27.3 SDK distinguishes three checks.

- `CGPreflightPostEventAccess()` checks event synthesis. Setup polls this value and advances to the optional trial when it becomes true.
- `AXIsProcessTrusted()` can return true for access to just one app. The target option for `AXIsProcessTrustedWithOptions` scopes checks to named apps. Neither establishes system-wide input filtering.
- The PIN lock uses an active Core Graphics event tap. Input Monitoring alone covers listening and cannot establish that the filter can suppress input.

For a full verification, record a fresh user-authorized transition from missing access to the trial prompt in the same setup process. Check actual input blocking separately in a supervised trial. A delivered notification, a Settings window, or a successful preflight alone cannot verify all three steps.
