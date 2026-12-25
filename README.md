<div align="center">

<img src="docs/icon.png" width="120" alt="letitcook" />

# letitcook

**Lock your Mac. Let it cook.**

Leave it working, locked and dark, while you run Claude Code from your phone.

[![macOS](https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=white)](https://swift.org)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

</div>

One command keeps your Mac awake, turns off the screen light and sound, and locks it. People can't use it, but your AI agents can still click, type, and use browsers and simulators.

<div align="center">
<img src="docs/pin-screen.png" width="560" alt="The lock screen: Let it cook. This Mac is busy working." />
</div>

## Get started

**On macOS 27.3 or later**, the PIN lock needs existing input access. If you’re setting up a new build, see [input permissions](#input-permissions-for-the-pin-lock) before relying on the PIN lock.

```bash
brew install chandansgowda/tap/letitcook
letitcook setup    # choose a PIN and check input control access
letitcook          # every time you leave
```

**To unlock,** press any key, then touch the Touch ID sensor or type your PIN. Forgot it? Press L and use your Mac password. Brightness, sound and windows go back to how you left them.

## Input permissions for the PIN lock

When input access is missing, each run of `letitcook setup` can send a fresh **LetItCook needs input control** notification. Click it to open System Settings, or follow the instructions in Terminal if notifications are disabled.

Use the same copy of LetItCook for setup and locking. If you have both Homebrew and a local build, check the app path printed by setup when access is missing.

- **macOS 14–26** — Run `letitcook setup`. Click the notification or open **System Settings → Privacy & Security → Accessibility** manually and enable LetItCook. Leave setup running while you make the change.
- **macOS 27.0–27.2** — Review **Privacy & Security → Device Control and Data Access**. This build checks existing access and opens Privacy & Security from the notification. It does not initiate a new authorization request on macOS 27.
- **macOS 27.3 and later** — Clicking the notification tries to open **Privacy & Security → Accessibility** directly. If Settings ignores the link, select Accessibility manually. [Apple reserves the Accessibility list for designated assistive technologies](https://support.apple.com/en-us/148830). The current `./build.sh` output is ad-hoc signed and carries no Apple-approved assistive-technology entitlement. That’s why the page can open without showing a LetItCook toggle. Changing the signing certificate alone cannot supply that entitlement. Apple routes other apps to **System & App Protection Override**, which LetItCook does not request.

If access is unavailable on macOS 27, press **Ctrl-C** to exit setup. Use an already authorized copy if available, or run `letitcook --apple-lock` to use the macOS lock screen. Agents cannot interact with apps behind that screen.

Setup polls for event-posting access and advances to the optional trial when the check succeeds. The check alone cannot verify keyboard and mouse blocking. On macOS 27.4, we verified five consecutive notifications and direct navigation to Accessibility. Fresh authorization and automatic continuation after a new grant remain unverified.

### Running a local build

From the repository root, run the bundled executable explicitly so your shell doesn’t select an installed Homebrew copy.

```bash
./build.sh
app=.build/release/LetItCook.app
"$app/Contents/MacOS/letitcook" status
"$app/Contents/MacOS/letitcook" setup
```

## Commands

| Command | What it does | Agents can click in any app |
| --- | --- | --- |
| `letitcook` | Locks with your PIN or Touch ID. Keep the lid open. | Yes |
| `letitcook --apple-lock` | Locks with Apple's own lock screen. | No |
| `letitcook --lid` | Keeps running with the lid closed, on Apple's lock. Asks for your Mac password. | No |
| `letitcook setup` | Sets or keeps your PIN and checks input access. | |
| `letitcook status` | Shows what's on right now. | |
| `letitcook stop` | Stops, and leaves the Mac on Apple's lock. Works from your phone. | |

Terminal work, file edits and web requests carry on in every mode. Browser tools such as Claude in Chrome work inside the page, not through the mouse, so they carry on too. Behind Apple's lock, pages pause whenever the agent isn't using them. Simulators and other apps need plain `letitcook`.

Add `--yes` to skip the countdown.

## With Claude Code

1. In `/config`, turn on **Remote Control for all sessions**.
2. Check that your session shows up in the Claude app on your phone.
3. Plug in the Mac, run `letitcook` in a new terminal tab, and leave the terminal open.

Other agents and long-running jobs work the same way.

## How it works

- **Blocks people, not programs.** macOS marks real key presses and clicks differently from ones sent by software. `letitcook` drops the real ones.
- **Dark, but still drawing.** Browsers slow down when they're covered or the display sleeps. `letitcook` turns the backlight to zero instead, so nothing slows down.
- **Private.** No network requests, no tracking.

## How safe is it?

It stops family, friends and colleagues, **not a skilled attacker**. Use `letitcook --apple-lock` for real protection. If the lock crashes or someone enters ten wrong PINs, Apple's lock takes over. See [SECURITY.md](SECURITY.md) for the known limits.

## Problems?

| Problem | Fix |
| --- | --- |
| No setup banner | Check Notification Center and **System Settings → Notifications → LetItCook**. If setup reports an invalid signature, rebuild the local app with `./build.sh` or reinstall a trusted copy. |
| Permission is missing after an update | Ad-hoc builds can have different signing identities. Check the app path and follow the [instructions for your macOS version](#input-permissions-for-the-pin-lock). |
| Stuck on the lock | Click the Touch ID or power button and use your Mac password. |
| Brightness or sound is wrong after a restart | Run `letitcook stop`. |
| Mac stays awake with the lid closed | Run `sudo pmset -a disablesleep 0`. |

For anything else, include relevant lines from `~/Library/Application Support/letitcook/letitcook.log` in your issue. Redact usernames and personal paths before posting.

## Uninstall

```bash
brew uninstall letitcook
rm -r ~/Library/Application\ Support/letitcook
```

## Contributing

Pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers building from source.

[MIT](LICENSE) © chandansgowda
