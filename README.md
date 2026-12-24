<div align="center">

<img src="docs/icon.png" width="120" alt="away" />

# away

**Leave your Mac working, locked and dark, while you run Claude Code from your phone.**

[![macOS](https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=white)](https://swift.org)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

</div>

AI agents can work for hours, but only if your Mac stays awake and nobody touches it. Type `away` before you leave, and your Mac:

- **stays awake**, even with the lid closed if you want
- **goes dark and silent**
- **locks**, so nobody else can use it
- **keeps working**, so agents can still click, type, and use browsers and simulators

When you come back, touch the Touch ID sensor or enter your PIN. Your brightness, volume and windows return to how you left them.

<div align="center">
<img src="docs/pin-screen.png" width="620" alt="The PIN screen: This Mac is busy working" />
</div>

## Install

With [Homebrew](https://brew.sh):

```bash
brew install chandansgowda/tap/away
```

From source:

```bash
git clone https://github.com/chandansgowda/away.git
cd away
./build.sh
```

Building needs Apple's Command Line Tools (`xcode-select --install`). The last line of the build shows where `Away.app` is. The command is inside it, at `Away.app/Contents/MacOS/away`.

## Set up once

```bash
away setup
```

1. Choose a 4-digit PIN.
2. Switch on **Away** when macOS opens the Accessibility settings. This is what lets it block the keyboard and mouse.
3. Try it for 30 seconds. The trial unlocks by itself.

## Use it

**Leaving:**

```bash
away
```

It counts down for 3 seconds, or 5 on battery, and then locks. Press Return to lock at once. To cancel, press Ctrl-C, or N and then Return.

**Coming back:** press any key to show the PIN screen, then use any of these:

| To unlock | Do this |
| --- | --- |
| Touch ID | Rest your finger on the sensor. No click needed. |
| PIN | Type your 4 digits. |
| Mac password | Press L, then unlock Apple's lock screen as usual. |

## Commands

| Command | What it does |
| --- | --- |
| `away` | Locks with your PIN or Touch ID. Agents can still use the screen. |
| `away --apple-lock` | Locks with Apple's own lock screen. Agents can't use the screen. |
| `away --lid` | Keeps running with the lid closed. Uses Apple's lock and asks for your Mac password. |
| `away setup` | Sets or changes the PIN, and grants the permission. |
| `away status` | Shows whether away mode is on, plus lock, power, lid, PIN and permission. |
| `away stop` | Ends away mode and leaves the Mac on Apple's lock. Safe to run from your phone. |
| `away --help` | Lists the commands. |
| `away --version` | Shows the version. |

Add `--yes` to `away`, `--apple-lock` or `--lid` to lock without the countdown.

### Which one should I use?

| | `away` | `away --apple-lock` | `away --lid` |
| --- | --- | --- | --- |
| Terminal work, file edits, web requests | Yes | Yes | Yes |
| Agents clicking and typing on the screen | Yes | No | No |
| Lid | Open | Open | Closed or open |
| Unlock with | Touch ID, PIN or Mac password | Touch ID or Mac password | Touch ID or Mac password |
| Protection | Stops people around you | Apple's lock | Apple's lock |

## Using it with Claude Code

1. In Claude Code, run `/config`. Turn on **Remote Control for all sessions** and push notifications for required actions.
2. Start your session and check that it shows up in the Claude app on your phone.
3. Plug in the Mac, open a new terminal tab and run `away`.

Leave the terminal open, because closing it ends your session. After a restart or power cut, the Mac needs your password in person before anything can run again.

It isn't tied to Claude Code. Anything that runs on your Mac keeps running.

## How it works

**Blocking people, not programs.** macOS marks input from a real keyboard, mouse or trackpad with process ID 0. Input sent by a program carries that program's ID. `away` drops the first kind and lets the second through. Tools that re-send real input, such as Karabiner and Logi Options+, are blocked by name.

**A dark screen that still draws.** Browsers slow down pages that are covered or on a sleeping display. So `away` keeps the display on and turns its backlight to zero, with nothing on top. In our tests Chrome drew 120 frames per second this way, and 0 to 10 behind a covering window.

**Browsers in view.** If other windows hide the browser you used last, `away` hides the terminal or brings the browser forward. Everything goes back when you unlock.

**Sound.** Every output device is muted, so unplugging headphones doesn't bring the sound back.

## How safe is it?

It stops family, friends and colleagues from using your Mac. **It is not protection against a skilled attacker.** Use `away --apple-lock` for that.

When something goes wrong, it switches to Apple's lock and keeps the Mac awake and muted:

- the lock crashes
- someone enters ten wrong PINs, with a growing wait after the fifth
- someone types while a password field is open, when macOS hides typing from tools like this one

It makes no network requests and collects nothing. The known limits are listed in [SECURITY.md](SECURITY.md).

## Troubleshooting

| Problem | What to do |
| --- | --- |
| It says the permission is missing | Run `away setup`. This is normal after an update, because macOS sees each new version as a new app. |
| I'm stuck on the lock | Click the Touch ID or power button and unlock with your Mac password. If that fails, hold the power button to restart. |
| Apple's lock appeared by itself | One of the cases under [How safe is it?](#how-safe-is-it) happened. The log says which. |
| An agent can't click on the screen | Check `away status`. Agents can't use the screen while Apple's lock is on. |
| Brightness or sound is wrong after a restart | Run `away stop`. It puts the saved settings back. |
| The Mac stays awake with the lid closed, but away mode is off | Run `sudo pmset -a disablesleep 0`. |

The log is at `~/Library/Application Support/away/away.log`.

## Update and uninstall

```bash
brew upgrade away && away setup     # Return keeps your PIN
```

```bash
brew uninstall away
rm -r ~/Library/Application\ Support/away
tccutil reset Accessibility io.github.chandansgowda.away
```

## Compatibility

Needs macOS 14 or later. It has been tested on one Mac so far, a MacBook Pro with M4 Pro on macOS 27. Reports from other Macs, and from people with external monitors, are very welcome.

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © chandansgowda
