# Ledge

A Dock that does more. Ledge takes the place of the Mac's Dock: a Liquid Glass strip at the bottom of the screen
with live tiles, your apps (and whatever else is running), your folders and the Trash. It is on every desktop and
never takes focus from the app you are in.

## Install

On an Apple silicon Mac, paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/NamanGuggilam/dock/main/install.sh | bash
```

It fetches the source, builds it on your Mac (this needs Apple's free Command Line Tools; the script asks for them if they are missing) and puts Ledge in `~/Applications`. Run it again to update. Built and used on macOS 27; no developer account needed.

**Ledge takes the place of the Mac's Dock** while it runs (it sets the Dock to stay hidden) and gives it back when you quit Ledge. To remove it, quit Ledge and delete `~/Applications/Ledge.app`.

## The three apps together

This is one of three Mac apps made to work as a set. Each works on its own; together they share a focus mode, a
day plan and one command.

| App | What it is |
|---|---|
| [Lumen](https://github.com/NamanGuggilam/lumen) | A browser with Spaces, a tab tree and a Liquid Glass look |
| [Ledge](https://github.com/NamanGuggilam/dock) | A dock with live tiles, a Spotlight-style launcher (find apps and files, run actions, ask Claude) and a morning planner |
| [NotchPad](https://github.com/NamanGuggilam/notchpad) | Notes, tasks, a clock and a Claude terminal in the notch |

### Set up all three

1. Install them, one after the other (paste into Terminal):

   ```sh
   for app in lumen dock notchpad; do
     curl -fsSL https://raw.githubusercontent.com/NamanGuggilam/$app/main/install.sh | bash
   done
   ```

2. Let the `desk` command be found (Ledge installs it in `~/.local/bin`):

   ```sh
   echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
   desk status      # should print the state of Zen and today's plan
   ```

3. Make Lumen the default browser: System Settings, Desktop & Dock, Default web browser. Links opened from the
   dock, the notch and `desk open` then land in Lumen.
4. Optional, for the parts that use Claude (the morning planner, the dock's assistant, NotchPad's ask bar and
   terminal): install [Claude Code](https://claude.com/claude-code) and sign in once by running `claude`.
5. Allow what macOS asks for the first time each app needs it (Calendar and Reminders for the plan and the clock;
   Accessibility for Ledge's window tiles).

There is nothing to connect by hand: the apps find each other through two small files and macOS notifications.

### What then works across them

- **Zen (focus mode).** Start it anywhere: the leaf button in NotchPad, the Zen tile on the dock, Lumen's Zen
  command, or `desk zen start "Problem set" 50`. All three follow: Lumen blocks the distracting sites and hides
  its extras, the dock drops to the tiles you need, and NotchPad shows the task and the time left. Ending it in
  one ends it in all. (Shared file: `~/Library/Application Support/DeskZen/state.json`.)
- **The day plan.** Ledge asks each morning what you want to get done and builds a timed plan (this part needs
  Claude Code). The dock's plan tile shows the current block, NotchPad announces each block as it starts, and
  clicking that announcement starts Zen for the block and opens its pages in Lumen.
  (Shared file: `~/Library/Application Support/Ledge/plan.json`.)
- **One command, `desk`**, for scripts and assistants:

  | Command | Does |
  |---|---|
  | `desk status` | Zen and the plan, in a few lines |
  | `desk zen start [task] [minutes]`, `desk zen stop` | Focus mode in all three |
  | `desk plan`, `desk plan change <words>` | Show today's plan; change it in plain words |
  | `desk todo done <n>` | Tick a to-do off |
  | `desk task add <words>`, `desk note add <words>` | Add to NotchPad's tasks and notes |
  | `desk open <address or words>` | Open a page or a search in Lumen |
  | `desk launcher`, `desk settings`, `desk notch [page]` | Open the dock's launcher or settings, or a NotchPad page |

- **Small links.** NotchPad's "All apps" button opens Ledge's launcher; the dock's launcher can open pages in
  Lumen; `notchpad://open/<page>` opens a NotchPad page from anywhere.

Designed and directed by Naman Guggilam; the code was written with Claude Code.

## Replacing the Dock
- macOS has no switch to remove its Dock, so Ledge keeps it out of the way: auto-hide on, with a delay so long it
  never shows (`com.apple.dock` `autohide` and `autohide-delay`). The earlier values are remembered and put back
  when you turn off **Replace the Mac's Dock** (right-click the strip) or quit Ledge, including when it is stopped
  from outside. If Ledge ever dies without doing that:
  `defaults delete com.apple.dock autohide-delay; killall Dock`
- The first run starts with Finder and the apps that were in the Mac's Dock.
- Not there yet: badges on app icons, minimised windows, the app's own Dock menu, bouncing on launch. Windows are
  not kept clear of the strip (the system only does that for its own Dock).

## Hiding, and the look
- By default the strip slides away when the pointer leaves and comes back at the screen edge; it can instead shrink to
  one button or stay visible. The gear tile opens Settings: Liquid Glass (regular or clear), frosted or a solid colour,
  a tint, tile size, gap, corner radius, edge and alignment, which tiles show, favourites and folders.
- The Mac Dock's bounce is switched off while Ledge replaces it; Ledge pulses an app's icon while it launches, and can
  show badges (needs Accessibility permission).

## Docks and widgets
The gear tile opens the Dock Manager: a list of docks (the main one, and any you add, pinned to an edge or floating
with a drag grip), each with Items (widgets, apps, folders, links), Style (theme, material, tint, icon size, spacing,
thickness, corner), Position and Behaviour. The widget catalogue is in `Sources/Ledge/Widgets*.swift`: one `WidgetDef`
per widget, wide on a horizontal dock and compact on a vertical one. `LEDGE_GALLERY=1` opens a window showing all of
them; `LEDGE_GALLERY_SHOT=<file>` saves that as a picture.

## Claude bar (Command-Space)
One floating glass field, where Spotlight and Siri are on macOS 27. Type to find an app, a file or an action, or ask
Claude in plain words; the answer appears under the field and the next thing you type is a follow-up (Esc ends it).
Drag it anywhere and it reopens there.

- Command-1 Apps, Command-2 Files, Command-3 Actions (built-in ones and your Shortcuts), Command-4 Clipboard
  (Return pastes into the app in front). The same key again, Backspace in an empty field, or Esc leaves the mode.
- Return does the selected row; Shift-Return always asks Claude; Command-Return shows an app or file in Finder;
  Up Arrow in an empty field brings back what you asked before.
- Google: questions about your mail, calendar or Drive go to the Gmail, Google Calendar and Google Drive connectors
  of your Claude account (mail only: the main Gmail; the calendar is read from this Mac, and Drive is only opened, because those two connectors are signed in to another account). Claude can read, search and save a Gmail draft, and can search the web for any question. It is not given the tools that send,
  delete, label, share or change anything. Google Keep has no connector: the bar can only open it.

- Ask about what is in front: Shift-Command-Space reads the text you have selected (or else the document or page
  in the front window) and opens the bar to ask about it, with Summarize, Explain and Key points one click away.
  It is read only when you press the shortcut and sent to Claude only when you ask.
- Morning brief: type `brief` (or use the Morning Brief action or dock widget) for the weather, research answers
  that finished overnight, today's calendar and the mail that needs a reply.

## Launcher
Every app on the Mac, full screen over blurred glass: the Apps button, All Apps, or Option-Space. Type
to search (initials work: "gc" finds Google Chrome), type a sum to get its answer, arrows and Return to open, Esc to
close. The bar is also Claude: type a question or what you want done ("turn the volume down and open Notes") and press
Return (Shift-Return always asks). Claude answers and Ledge carries out a fixed set of actions (open an app, a site or
a settings pane, search, volume, dark mode, Zen, copy); Claude never runs commands itself. It uses the `claude` tool
on this Mac with your account; what you type and your app names are sent. Obvious commands ("open notes", "volume 30",
"dark mode", "zen ACT prep", "settings wifi", "search …") are done by Ledge itself with no round trip; other questions go
to the fastest model.

### Inside other apps
The bar can also add a calendar event or a reminder (EventKit), make a note in Notes, play / pause / skip what is
playing, and draft an email or a message. Things of your own are made directly; anything that goes to another person is
only drafted (the mail compose window, or Messages with the text ready), and you send it. Each permission (Calendars,
Reminders, Contacts for looking up a name's number, Automation for Notes) is asked for the first time it is needed.

## Research mode
In the Claude bar (or the launcher) type `research` and what you want looked into, pick the folder, press Return. Claude runs in the
background in that research folder (so its notes and Claude's memory of it apply) with read-only tools and web search;
it cannot change files or run commands. The answer is saved as Markdown in `~/Documents/Ledge Research/` and listed on
the Research tile, which pulses while a job runs and plays a sound when one finishes. Folders are set in the Dock
Manager, General. `Ledge --research "<question>" <folder>` runs one from the command line.

## Zen
The leaf tile is one switch for the desktop. Click it, say what you are working on (or nothing), and start.
- Plain Zen: Ledge keeps only its working tiles and closes (and keeps closed) apps whose name has a word from the list
  in Settings.
- With a task ("ACT prep"): also, every other app is hidden until you come back, and Claude (the `claude` tool on this
  Mac, your own account; only the task text is sent) can suggest the sites and apps the task needs.
- Dimming: everything but the window you are working in is dimmed (a see-through sheet kept just under the front
  window; clicks pass through). Turn it off in Settings, Zen.
- Timed sessions: pick 25, 50 or 90 minutes when starting; Zen ends itself and the tile shows the minutes left.
- Any app can start it: NotchPad's focus timer and its task list start Zen too, and Ledge follows (hides the other
  apps for a task, asks Claude what the task needs).
- Pulls: an app from the list that is opened during Zen is closed again and counted in
  `~/Library/Application Support/DeskZen/pulls.jsonl` (Lumen adds resting sites); NotchPad shows the total when Zen ends.
- Other apps can ask Ledge for the launcher (`com.naman.ledge.launcher`) or Dock Settings (`com.naman.ledge.settings`)
  with a distributed notification; NotchPad's round buttons do.
- The other apps follow a small contract: `~/Library/Application Support/DeskZen/state.json`
  (`{"on": true, "task": "ACT prep", "allow": ["act.org"], "music": true}`) and the distributed notification
  `com.naman.zen.changed`. Lumen keeps only the task's tabs and sites; NotchPad keeps its working tabs.

## Day plan

The first time the Mac is used after 5 AM, a glass panel asks "What's the plan?". Type it however it comes out. Ledge
adds today's calendar and what the main inbox is waiting on (read-only), and Claude (the `claude` tool, your
own account) lays the day out: timed blocks around the events already there, a to-do list, pages to open for a block,
and any email drafts you asked for.

- Nothing changes until **Put it on my calendar**: then the blocks become calendar events (their notes start with
  "Planned by Ledge"; a new plan replaces only those, never your own events) and drafts are made in Gmail, never sent.
- **Change the plan** takes a sentence ("physics ran long, push everything an hour"); the calendar follows.
- Open it any time: "Plan My Day" in the Claude bar, the "Today's plan" tile, or NotchPad's Tasks page (which shows the
  same plan and ticks the same to-dos; the file is `~/Library/Application Support/Ledge/plan.json`, change notice
  `com.naman.plan.changed`, and `com.naman.ledge.plan` opens the panel).
- Switch the morning question off in Dock Settings, Day plan.

## Widget catalogue

Every widget from the owner's two reference pictures can be added (Dock Settings, Widgets), in the same black-tile look.
New groups: People (contact, favourite faces), Markets (stock list, chart, detail: Yahoo's public chart data),
Business and Developer (revenue, visitors, followers, Shopify, Resend, Dub, Claude tokens, GitHub contributions), more
weather (hourly, conditions, four-day, place), Mail and Notes tiles, sound output, microphone level, voice recorder.

- Real without set-up: stocks, GitHub contributions, Claude tokens (from this Mac's own logs), system, weather (after a
  city is set), calendar, reminders.
- Business tiles show "–" and "Click to set up" until you give each a number or a JSON address with a path to the value;
  an Authorization value goes in the Keychain. No numbers are ever made up.
- Mail, Notes, Contacts and the microphone are only asked for after you click that widget.
- `Ledge --gallery-shot out.png [id,id] [size]` draws the catalogue (or a few widgets) offscreen.

## Dark Glass

The "Dark Glass" theme (Dock Settings, Style) is Liquid Glass with a black wash, like NotchPad's card; what sits on a
dark dock is drawn light. Docks that were on plain glass moved to it in settings version 8.

## The `desk` command

`~/.local/bin/desk` (source: `Tools/desk.swift`, built by `build.sh`) is one command for the dock, NotchPad and Lumen,
for scripts and for an assistant that works the Mac. It uses only the shared files and notices the apps already use.

    desk status                          Zen, the block under way, to-dos left
    desk zen start [task] [minutes]      desk zen stop
    desk plan                            desk todo done <n>          desk plan-panel
    desk plan change <what to change>    (the dock re-plans; the calendar follows if the plan was on it)
    desk task add <words>                desk note add <words>       (NotchPad)
    desk open <address or words>         (a page or a search, in Lumen)
    desk launcher | settings | notch [page]

## Minimised windows
The Minimised tile lists every minimised window; click one to bring it back. It needs Accessibility permission
(reading other apps' windows). Which desktop a window is on is not something macOS tells other apps.

## Tiles
- **Apps** and **Open**: your favourites and most used apps; everything that is running.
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

## Licence

MIT. See `LICENSE`.
