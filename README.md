<p align="center">
  <img src="docs/logo.svg" width="120" alt="hyprhand mobile logo">
</p>

# Hyprhand Mobile

The Android app for [hyprhand](https://github.com/rd6260/hyprhand): control your Hyprland desktop
from your phone with a trackpad, keyboard, gamepad, media controls, file transfers and more.

<p>
  <img src="docs/screenshots/deck.png" width="200">
  <img src="docs/screenshots/remote-Keys.png" width="200">
  <img src="docs/screenshots/audio.png" width="200">
  <img src="docs/screenshots/system.png" width="200">
</p>

## Install

1. Set up and start the [hyprhand server](https://github.com/rd6260/hyprhand#setup) on your PC.
2. Download the APK from [Releases](https://github.com/rd6260/hyprhand-mobile/releases).
   `arm64-v8a` fits most phones; `universal` runs on any. Needs Android 10 or newer.
3. Open the app, scan for your PC (a "rig") or type its address, and log in with your PIN.


> [!NOTE]
> The server listens only on `127.0.0.1` by default. To reach it by IP, set `server.bind` in its
> config; otherwise use Tailscale Serve.

## Features

| Page | What it does |
| --- | --- |
| **Deck** | Live view of every monitor: workspaces, DPMS, brightness, and a window list where you drag a window onto a workspace to move it. Context buttons for the focused app, with volume and now playing pinned at the bottom. |
| **Remote** | Trackpad (tap, two-finger scroll and right-click, pinch), an on-screen keyboard with modifier keys, and a text box that types straight into the PC. |
| **Buttons** | Map the volume and power buttons to chains of key combos and commands. Works over the lock screen through a standby face. |
| **Gamepad** | A landscape Xbox 360 controller. Edit and save layouts, tune the sticks (curve, dead zone, centre), feel rumble from games, and run volume-button macros. |
| **Audio** | Media player with seek, volume, mic and speaker mute, and output and input device switching. |
| **Commands** | One-tap shell commands defined on the PC, which you can add and edit from the phone. A home screen widget runs them too. |
| **Modes** | Trigger the PC's scenes, such as *Focus* or *Movie*. |
| **Screen** | Low-FPS live view of any monitor, with zoom. In control mode, tap to click, drag to drag and hold to right-click. |
| **Files** | Screenshots and webcam frames to the gallery, and a two-way clipboard. Send files to the PC (also from the share sheet) and receive the ones `hyprhand send` queues. Transfers run in the background, have no size limit and resume after a dropped connection. |
| **System** | CPU, RAM, GPU and VRAM usage and temperatures, Tailscale status, screen lock, and the top processes with kill. |
| **Config** | Edit the PC's `commands`, `modes`, `context`, `fleet` and `theme` in place. |
| **Settings** | Green, Amber, Ice or Auto theme (shared with the PC), haptics, natural scrolling, trackpad speed, keep screen on, CRT scanlines. |

## Screenshots

| Rig picker | Deck | Trackpad | Buttons |
|---|---|---|---|
| <img src="docs/screenshots/picker.png" width="180"> | <img src="docs/screenshots/deck.png" width="180"> | <img src="docs/screenshots/remote.png" width="180"> | <img src="docs/screenshots/remote-Buttons.png" width="180"> |

| Commands | Screen | Files | Config |
|---|---|---|---|
| <img src="docs/screenshots/commands.png" width="180"> | <img src="docs/screenshots/screen.png" width="180"> | <img src="docs/screenshots/files.png" width="180"> | <img src="docs/screenshots/config.png" width="180"> |

| Settings | Modes | More |
|---|---|---|
| <img src="docs/screenshots/settings.png" width="180"> | <img src="docs/screenshots/modes.png" width="180"> | <img src="docs/screenshots/more.png" width="180"> |

<img src="docs/screenshots/deck-land.png" width="560">

## Development

Building, tests, screenshots and releases are in [docs/development.md](docs/development.md).

## Credits

The Gamepad page was inspired by [gamypad](https://github.com/abhijeetsagr-g/gamypad) by
[@abhijeetsagr-g](https://github.com/abhijeetsagr-g).
