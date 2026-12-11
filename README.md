# Ledge

A Dock that does more. Ledge takes the place of the Mac's Dock: a Liquid Glass strip at the bottom of the screen
with live tiles, your apps (and whatever else is running), your folders and the Trash. It is on every desktop and
never takes focus from the app you are in.

## Replacing the Dock
- macOS has no switch to remove its Dock, so Ledge keeps it out of the way: auto-hide on, with a delay so long it
  never shows (`com.apple.dock` `autohide` and `autohide-delay`). The earlier values are remembered and put back
  when you turn off **Replace the Mac's Dock** (right-click the strip) or quit Ledge, including when it is stopped
  from outside. If Ledge ever dies without doing that:
  `defaults delete com.apple.dock autohide-delay; killall Dock`
- The first run starts with Finder and the apps that were in the Mac's Dock.
- Not there yet: badges on app icons, minimised windows, the app's own Dock menu, bouncing on launch. Windows are
  not kept clear of the strip (the system only does that for its own Dock).

## Tiles
- **Clock**: time and date.
- **Weather**: off until you type a city (click the tile). Uses Open-Meteo; the city name and its coordinates are the only things sent.
- **Focus timer**: click to start or pause; right-click to skip, reset or pick 15 / 25 / 50 minutes. A sound marks the end of each stretch.
- **System**: processor, memory and battery as three bars; click for the numbers.
- **Clipboard**: the last 25 pieces of text you copied; click one to copy it again. Kept in memory only. What a password manager marks as hidden is never kept.
- **Keep awake**: stops the display sleeping while it is on.
- **Shelf**: drop files on it to hold them; drag them out later. The files are not moved or copied.
- **Apps**: your apps, then any other running app (a dot marks running ones; the one in front is tinted). Click to open or bring forward; right-click to hide, quit, reorder, keep or remove. Drop an app on the strip to add it.
- **Folders**: click to see what is in it, newest first. Drop a folder on the strip to add it.
- **Trash**: click to open it; drop files on it to move them to the Trash.

Right-click the strip for: which tiles show, the edge (left, right, top, bottom), the size, Replace the Mac's Dock, Stay Above Windows,
Open at Login, Quit.

## Build
Needs only the Xcode Command Line Tools.

    ./build.sh        # builds, runs the self-check, installs ~/Applications/Ledge.app

`Ledge --self-test` runs the checks of the pure logic on their own.

## Notes
- SwiftUI's `@State` is a macro this toolchain cannot expand without full Xcode: views use `@ViewState`
  (`typealias ViewState = State`).
- The app is ad-hoc signed. Settings are in UserDefaults (`com.naman.ledge`, key `config`).
