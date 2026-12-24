# Security

## What the PIN lock is for

It keeps people around you from using your Mac while agents work. It is a filter running in your own account, not part of macOS. Use `letitcook --apple-lock` when you need a real lock.

## Known limits

- Any program already running as you can end the lock process. A second process then puts Apple's lock up, in 43 milliseconds when we tested it, but a program that kills both would leave the Mac open.
- When a password field is open, the first key someone types reaches that field before Apple's lock appears.
- If an agent types into a password field with simulated key presses, Apple's lock may also appear.
- Tools that re-send real input are blocked by name. One we don't know about would get through. Please report it.
- The PIN is stored as a salted, slow hash in a file only you can read. Four digits can be guessed by anyone who can read that file, but they would already be in your account.
- `letitcook` uses private Apple functions for brightness and for Apple's lock. A macOS update could break them.

## Admin rights

Only `letitcook --lid` asks for them. It runs a short script made of Apple's own tools, which turns lid sleep off and turns it back on when you unlock or stop, or when the battery drops below 15%. Nothing with admin rights stays installed.

## Reporting a problem

Please use GitHub's private vulnerability reporting on this repository instead of a public issue.
