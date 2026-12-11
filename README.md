# Ledge

A second Dock for the Mac: a floating strip of live tiles and your own apps and folders. It sits on a screen edge
beside the real Dock, on every desktop, and never takes focus from the app you are in.

## Tiles
- **Clock**: time and date.
- **Weather**: off until you type a city (click the tile). Uses Open-Meteo; the city name and its coordinates are the only things sent.
- **Focus timer**: click to start or pause; right-click to skip, reset or pick 15 / 25 / 50 minutes. A sound marks the end of each stretch.
- **System**: processor, memory and battery as three bars; click for the numbers.
- **Clipboard**: the last 25 pieces of text you copied; click one to copy it again. Kept in memory only. What a password manager marks as hidden is never kept.
- **Keep awake**: stops the display sleeping while it is on.
- **Shelf**: drop files on it to hold them; drag them out later. The files are not moved or copied.
- **Apps and folders**: drop an app or a folder on the strip (or right-click, Add App… / Add Folder…). Click an app to open it; click a folder to see what is in it, newest first.

Right-click the strip for: which tiles show, the edge (left, right, top, bottom), the size, Stay Above Windows,
Open at Login, Quit.

## Build
Needs only the Xcode Command Line Tools.

    ./build.sh        # builds, runs the self-check, installs ~/Applications/Ledge.app

`Ledge --self-test` runs the checks of the pure logic on their own.

## Notes
- SwiftUI's `@State` is a macro this toolchain cannot expand without full Xcode: views use `@ViewState`
  (`typealias ViewState = State`).
- The app is ad-hoc signed. Settings are in UserDefaults (`com.naman.ledge`, key `config`).
