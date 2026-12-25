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

```bash
brew install chandansgowda/tap/letitcook
letitcook setup    # choose a PIN and check input control access
letitcook          # every time you leave
```

**To unlock,** press any key, then touch the Touch ID sensor or type your PIN. Forgot it? Press L and use your Mac password. Brightness, sound and windows go back to how you left them.

## Commands

| Command | What it does | Agents can click in any app |
| --- | --- | --- |
| `letitcook` | Locks with your PIN or Touch ID. Keep the lid open. | Yes |
| `letitcook --apple-lock` | Locks with Apple's own lock screen. | No |
| `letitcook --lid` | Keeps running with the lid closed, on Apple's lock. Asks for your Mac password. | No |
| `letitcook setup` | Changes the PIN or grants the permission. | |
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
| Permission is missing after an update | On macOS 14–26 run `letitcook setup`, then click the notification or enable LetItCook manually in **System Settings → Privacy & Security → Accessibility**. Check the app path printed by setup. Ad-hoc builds can have different signing identities. |
| No LetItCook toggle on macOS 27 | [Apple split these settings in 27.3](https://developer.apple.com/news/?id=oqng0zjk). Accessibility is reserved for designated assistive apps. The notification opens Privacy & Security for review. Setup checks for existing access and does not request System & App Protection Override. Without existing access, press Ctrl-C and use a previously authorized build if available. |
| Stuck on the lock | Click the Touch ID or power button and use your Mac password. |
| Brightness or sound is wrong after a restart | Run `letitcook stop`. |
| Mac stays awake with the lid closed | Run `sudo pmset -a disablesleep 0`. |

For anything else, open an issue with the end of `~/Library/Application Support/letitcook/letitcook.log`.

## Uninstall

```bash
brew uninstall letitcook
rm -r ~/Library/Application\ Support/letitcook
```

## Contributing

Pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers building from source.

[MIT](LICENSE) © chandansgowda
