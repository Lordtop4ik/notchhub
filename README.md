# NotchHub

**English** · [Русский](README.ru.md) · [Releases](https://github.com/Lordtop4ik/notchhub/releases)

NotchHub puts playback controls, a file tray and small widgets at the top of your screen. Hover over the island to expand it. Open **Nook** to control music or **Tray** to keep files handy while you switch apps.

| Platform | Download | Requirements |
| --- | --- | --- |
| macOS | [1.0.9 · Stable · DMG](https://github.com/Lordtop4ik/notchhub/releases/download/v1.0.9/NotchHub-macOS.dmg) | Apple silicon, macOS 14 or later |
| Linux | [1.0.13 · Pre-release · DEB](https://github.com/Lordtop4ik/notchhub/releases/download/linux-v1.0.13/notchhub_1.0.13_all.deb) | Ubuntu or Debian with Python 3.10+ and PyQt6 |

Only the music widget is enabled in Nook on first launch. Transparency, artwork glow and download monitoring start off. You can enable each separately in Settings. Existing appearance preferences survive updates.

## See it on Mac

**Vinyl** · The tonearm lifts as the record changes. The label stays upright while the grooves spin. Choose **Settings → Appearance → Player Style → Vinyl** to switch from the default classic player.

![Changing records in Nook](docs/music.gif)

**Tray** · Drop files onto the highlighted area. New files appear on the right. Select several with ⌘ or ⇧ to copy them or send them via AirDrop. On macOS, press Space to preview the selected files in Quick Look. Press Space again to close it.

![Tray highlighting a drop and selecting multiple files](docs/tray.gif)

## macOS

1. Open the DMG, drag **NotchHub** into **Applications**, then eject the disk image.
2. Launch NotchHub from Applications. The build is ad hoc signed and has no Apple notarization. macOS may block the first launch.
3. Choose English (default) or Russian for setup and Settings. **Continue** opens the island even if you skip Accessibility.

| Enable | What it does |
| --- | --- |
| Accessibility | Lets NotchHub handle media keys and read track details from supported apps, including Yandex Music. |
| Inline Mirror | Requests camera access for a live preview. |
| Calendar | Requests access to show upcoming events. |
| Downloads Speed & Progress | Watches Downloads for changes and displays transfer activity. No Documents access is required at startup. |

If album art is missing after an update, check **System Settings → Privacy & Security → Accessibility**. If an old entry is still listed, remove it and add the copy you actually run. An ad hoc build can require fresh approval. Re-enable download monitoring after a signature change if needed.

When a player omits its cover, NotchHub may send the artist and track title to Yandex Music, iTunes or Deezer to find artwork. **Ambient Color Glow** uses the colors along the cover edges during playback.

**To share a file**, drag it onto the collapsed island. Drop on **AirDrop** to choose a recipient in macOS. Drop on **Tray** to keep a file handy. Tray remembers the original location of Finder files and stores its own copies of screenshot thumbnails. After a crash, Tray recovers new copies that reached disk before they appeared in the list. Files you removed stay out of the list.

In **Settings → General**, set independent volume and brightness key steps from 1 to 100% with up to two decimal places. Both default to 6.25%. Hold ⌥⇧ for a quarter step. Requires Accessibility access.

### Updates and downloads

If you are on the development feed, install **1.0.9** from the DMG once. Open **Settings → General → Software Updates** and click **Check Now** or let NotchHub check daily in the background. Daily checks are on by default and can be turned off here. NotchHub uses [Sparkle](https://sparkle-project.org/) to verify the signed feed and update from the stable channel. You choose when to install and restart. Keep the app in Applications, outside the mounted DMG.

Hover over a transfer for speed and downloaded bytes. If the source publishes a reliable total through macOS, the ring shows progress and the details include a percentage and estimated time remaining. For concurrent transfers, each file must have a known total. A pause alone never triggers a completion checkmark.

## Linux

From the directory containing the downloaded package, run

```sh
sudo apt install ./notchhub_1.0.13_all.deb
notchhub
```

You can also launch **NotchHub** from the applications menu. Choose English or Russian in **Settings → General**. Playback controls use MPRIS, so artwork and seeking depend on the player. For the camera preview, install `python3-pyqt6.qtmultimedia` if needed.

In Linux 1.0.13, select **Settings → Appearance → Player Style → Vinyl** for a turntable in both player views. The visualizer uses green for Spotify, red for YouTube and **Accent Color** for other or unidentified players. Click the expanded cover to bring supported players to the front.

Use **Settings → Updates** to check for a new package, authorize installation and restart. NotchHub verifies the package SHA-256 against the GitHub release before installation. Daily checks are on by default. Optional background downloads keep a verified package in memory until you quit. Installation still requires approval.

Scroll over the notch for volume (wpctl or pactl), hold Shift for brightness (brightnessctl) or Ctrl for smaller steps. Calendar events require a configured khal calendar. Optional dual drop zones copy file references to the clipboard on the left or add files to Tray on the right.

On GNOME Wayland, the package includes a positioning extension for GNOME Shell 45–51. Before GNOME discovers the extension on the next sign-in, NotchHub automatically uses XWayland so top-center positioning works immediately after installation without rebooting or manual flags, and preserves the working mode across in-app updates. Adjust **Top Offset** if needed. To force X11 explicitly, run `notchhub -platform xcb`.

### Linux fork enhancements (GNOME Wayland / XWayland)

- **Integrated into the GNOME top bar** — collapsed height matches the top panel (`28 px`), overlays at `y = 0` via XWayland (`BypassWindowManagerHint`), adds a subtle inset light-gray border along the sides and bottom, and hides the default GNOME clock while NotchHub is running (`notchhub-anchor@notchhub.local`). Requires `libxcb-cursor0` for Qt 6 XWayland (`xcb`).
- **Date, time, and system font when idle** — displays both date and time using the GNOME interface font (`org.gnome.desktop.interface font-name`). **Settings → Appearance** includes a date toggle and a clock font size control (`10–22 px`).
- **Desktop notifications (`Alerts` tab)** — captures incoming `org.freedesktop.Notifications.Notify` calls via `dbus-monitor` without replacing GNOME Shell. Flushes immediately on `int32 <expire_timeout>`, filters duplicate GNOME Shell forwards (`x-shell-sender`), shows unread badge and brief collapsed peek, and supports per-item dismiss and clear.
- **Enhanced Nook calendar** — hides the `Configure khal for events` notice when `khal` is absent (still loads events when available). Adds **Week / Month** views, `‹` / `›` navigation, reset-to-today on date click and on collapse, and double-click to open `gnome-calendar --date`.
- **Hover volume slider in the player** — speaker icon next to the Next button: click toggles mute, scroll adjusts volume, and hovering opens a floating vertical slider with jump-to-click (`wpctl` / `pactl`) without collapsing the notch.

## Build from source

Run these commands from the repository root. The macOS build uses Swift 6 and the macOS SDK. The DMG script uses Finder to arrange the installer window.

```sh
swift test
./build_app.sh
./build_dmg.sh
```

For maintainers, increment `CFBundleVersion` in `build_app.sh` for every update. After building the DMG, run `./Scripts/build_appcast.sh` on the Mac holding the `local.notchhub.app` Sparkle key in Keychain. Publish the exact DMG first and the matching signed `dist/appcast.xml` last under `v1.0.9`. Use a separate `linux-v1.0.13` pre-release for Linux. Never commit the private key.

The Linux package builder uses the Python standard library. Running the desktop app requires PyQt6 and D-Bus.

```sh
python3 -m unittest discover -s linux/tests
python3 linux/build_deb.py
```

Find the build outputs in `dist/`. The combined project lives on `main`, with `dev-macos` and `dev-linux` for platform work.

### Privacy (macOS 1.0.7 and Linux 1.0.13)

Daily update checks, crash reporting and usage analytics are on by default from first launch. Change each option in **Settings → General**. Existing opt-outs are preserved.

Crash reporting saves the faulting stack, OS, architecture, build and recent technical actions locally. macOS reads the previous process's Apple IPS report on relaunch if available. Linux captures unhandled Python exceptions, excluding native Qt crashes. In these builds detailed reports stay on the device. When both reporting and analytics are enabled, PostHog receives a crash event without a stack or exception text. PostHog EU counts launches, setup, feature enables, Tray additions and updates with a random ID per installation. No replay, screenshots, track names, file paths, exception text or user content are included in these events. Network providers can see the connection IP. Turning off reporting removes local exports. Turning off analytics clears the ID. No offline retry queue is kept. [Configuration and local diagnosis](Scripts/DIAGNOSTICS.md).
