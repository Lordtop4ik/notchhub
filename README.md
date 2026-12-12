# NotchHub

Clean-room macOS notch utility written in Swift and SwiftUI.

## Features
- **Interactive Notch Panel**: Automatically adapts to MacBook notch geometry (and works on non-notch displays), expands smoothly on hover, click, or file drag.
- **Nook Tab**: Now Playing media controls for Apple Music & Spotify, live clock, week calendar strip, and quick actions (screenshot, Tray, Calendar).
- **Tray Tab**: Drag-and-drop file shelf — drop files onto the notch to store them temporarily, drag them back out into any app, open in Finder, or share via AirDrop.
- **Mirror Tab**: Live horizontal-flipped webcam preview (camera activates only while the Mirror tab is open).
- **Menu Bar Control**: Runs as a lightweight accessory app (`LSUIElement`) with a menu bar icon to toggle the notch, switch tabs, or enable/disable hover-to-open.

## Build & Run
```bash
chmod +x build_app.sh
./build_app.sh
open dist/NotchHub.app
```
