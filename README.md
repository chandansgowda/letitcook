<div align="center">

<img src="docs/icon.png" width="120" alt="away" />

# away

**Leave your Mac working, locked and dark, while you run Claude Code from your phone.**

[![macOS](https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=white)](https://swift.org)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

</div>

One command keeps your Mac awake, turns off the screen light and sound, and locks it. People can't use it, but your AI agents can still click, type, and use browsers and simulators.

<div align="center">
<img src="docs/pin-screen.png" width="560" alt="The PIN screen: This Mac is busy working" />
</div>

## Get started

```bash
brew install chandansgowda/tap/away
away setup    # once: choose a PIN and allow Accessibility
away          # every time you leave
```

**To unlock,** press any key, then touch the Touch ID sensor or type your PIN. Forgot it? Press L and use your Mac password. Brightness, sound and windows go back to how you left them.

## Commands

| Command | What it does | Agents can use the screen |
| --- | --- | --- |
| `away` | Locks with your PIN or Touch ID. Keep the lid open. | Yes |
| `away --apple-lock` | Locks with Apple's own lock screen. | No |
| `away --lid` | Keeps running with the lid closed, on Apple's lock. Asks for your Mac password. | No |
| `away setup` | Changes the PIN or grants the permission. | |
| `away status` | Shows what's on right now. | |
| `away stop` | Ends away mode and leaves the Mac on Apple's lock. Works from your phone. | |

Terminal work, file edits and web requests carry on in every mode. Add `--yes` to skip the countdown.

## With Claude Code

1. In `/config`, turn on **Remote Control for all sessions**.
2. Check that your session shows up in the Claude app on your phone.
3. Plug in the Mac, run `away` in a new terminal tab, and leave the terminal open.

Other agents and long-running jobs work the same way.

## How it works

- **Blocks people, not programs.** macOS marks real key presses and clicks differently from ones sent by software. `away` drops the real ones.
- **Dark, but still drawing.** Browsers slow down when they're covered or the display sleeps. `away` turns the backlight to zero instead, so nothing slows down.
- **Private.** No network requests, no tracking.

## How safe is it?

It stops family, friends and colleagues, **not a skilled attacker**. Use `away --apple-lock` for real protection. If the lock crashes or someone enters ten wrong PINs, Apple's lock takes over. See [SECURITY.md](SECURITY.md) for the known limits.

## Problems?

| Problem | Fix |
| --- | --- |
| Permission is missing after an update | Run `away setup` again. macOS treats each version as a new app. |
| Stuck on the lock | Click the Touch ID or power button and use your Mac password. |
| Brightness or sound is wrong after a restart | Run `away stop`. |
| Mac stays awake with the lid closed | Run `sudo pmset -a disablesleep 0`. |

For anything else, open an issue with the end of `~/Library/Application Support/away/away.log`.

## Uninstall

```bash
brew uninstall away
rm -r ~/Library/Application\ Support/away
```

## Contributing

Pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers building from source.

[MIT](LICENSE) © chandansgowda
