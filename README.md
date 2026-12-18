# AppSwitcher

Menu-bar app that replaces the built-in ⌘⇥ switcher with one that lists only apps that have at least one window.

An app counts as having a window if it has one on any Space (including other desktops and full-screen Spaces), a minimized window, or windows hidden with ⌘H. Apps whose windows are all closed are left out, even while they keep running.

## Build / install

```sh
./build.sh            # builds build/AppSwitcher.app
./build.sh --install  # also copies it to /Applications and launches it
```

Grant Accessibility access when asked (System Settings › Privacy & Security › Accessibility). Until then, ⌘⇥ keeps opening the built-in switcher. Clicking the menu-bar icon (a 2×2 grid of squares), or ⌘Esc in any app (pressed again: closes it), opens a panel for opening an application, in the same place and moved and put back the same way as the ⌥⇥ panel (its position is kept separately): it shows a square grid, scrolling when it holds more, of the apps in /Applications, /System/Applications and ~/Applications, and their subfolders: the most used apps (counted by how often each is activated, from the first launch of this version on) in the first row, titled Frequently Used, then, under All Applications, the rest by name, with a dot under those that run. Typing filters them into one grid, names starting with the search first; hovering or the arrow keys select, clicking or Return opens, Esc clears the search or closes the panel, and a click elsewhere closes it. An app can be dragged out of the grid, which closes the panel once the drag leaves it: the Dock, AppTray and other apps add it, and Finder or the desktop makes an alias. ⌥⇥ in any app (pressed again: selects the next app, window or tab, starting over after the last; ⌃⇥, with or without ⌥, goes the other way; held: keeps moving down as a held ↓ does; releasing ⌥ leaves the panel open), opens a panel in the middle of the screen (or where it was last dragged: drag the strip along its top to move it, and the button on its top right puts it back; the button on its top left closes it) that lists what ⌘⇥ lists, in the same order and under the same settings (Each Window Separately, Apps Without Windows). An app with one window is one row; the windows of an app with more are listed under it, and the tabs of windows with a tab bar under their window (choosing a tab selects it and brings its window to the front). Tabs appear a moment after the panel opens. It scrolls past 70% of the screen height. Typing in its search field filters the list by app name, window title and tab title. Hovering or ↑ / ↓ selects (past the last row ↓ goes back to the first, and ↑ the other way round), clicking, Return or Tab switches as ⌘⇥ does (an app above its windows is brought to the front), Esc clears the search or, with it empty, closes the panel, and a click elsewhere closes it. Right-clicking (or ⌃-clicking) it opens the settings menu, which has a status card on top, then a card each for the ⌘⇥ switcher, the Dock and the blur: switch rows with a round icon that fills in when on, and chips for sizes. Clicking them does not close the menu. Launch at Login is at the bottom, or from the command line: `/Applications/AppSwitcher.app/Contents/MacOS/AppSwitcher --launch-at-login on|off`.

## Keys

Same as the built-in switcher:

- ⌘⇥ / ⌘⇧⇥: next / previous app; release ⌘ to switch
- while ⌘ is held: `` ` `` or ← / →  to move, ↑ / ↓ to move between rows, Esc to cancel, Return to switch, Q to quit the selected app, H to hide it
- switching to an app whose windows are all minimized restores all of them and brings them to the front; hold ⌥ when releasing ⌘ to do this for any app
- hovering selects, clicking switches
- tap ⌘, then press it again within 0.35 s and hold it: ⌘⇥ opens the built-in switcher for that press

Global, in any app:

- ⌥⇥: open the window/tab list; pressed again: next entry; held: keeps moving down
- ⌃⇥ (with or without ⌥): previous entry in the window/tab list
- ⌘Esc: open / close the application grid
- ⌘⌘B (tap ⌘, then hold it and press B): blur on / off for the current desktop
- ⌘⌘+ / ⌘⌘-: increase / decrease the blur amount; pressed twice quickly: maximum / minimum

Window/tab list (⌥⇥):

- typing filters by app name, window title and tab title
- ↑ / ↓: select (wraps around)
- Return or ⇥: switch
- Esc: clear the search, or close the panel when it is empty

Application grid (⌘Esc):

- typing filters by name
- arrow keys: select
- Return: open
- Esc: clear the search, or close the panel

## Each window separately

With Each Window Separately (menu-bar menu, ⌘⇥ Switcher card, on by default) on, every window is its own entry, named by its app and title, most recently focused first; switching to one brings that window to the front, switching Space and restoring it if minimized. Window focus is seen when an app activates and when the switcher opens, so windows changed within an app (⌘`, a click) move up only then. Q quits the window's app, removing all its windows.

## Apps without windows

With Apps Without Windows (menu-bar menu, ⌘⇥ Switcher card) on, they are listed too, faded, in the same most-recently-used order. Switching to one opens a new window, as clicking its Dock icon does.

## Window previews

With Window Previews (menu-bar menu, ⌘⇥ Switcher card) on, each app is shown as a snapshot of its front window with its icon in the corner. Selected Preview and Other Previews (chips in the same card) set the sizes of the selected app and the rest. Snapshots need Screen Recording access. Apps whose windows are all minimized or hidden show their last snapshot, or their icon if none was taken yet.

Icons are the size of the built-in switcher's icons (128 pt); apps wrap onto more rows instead of getting smaller, and also past the number set in Apps per Row (same card). Previews of apps that are not selected are always the Other Previews share of the selected one; when the previews do not fit in 90% of the screen at the set size, all of them get smaller together.

## Background blur

With Blur Behind ⌘⇥ Switcher (menu-bar menu, Blur card, on by default) on, the windows of all apps and the desktop behind the switcher are blurred while it is open.

With Blur Background (menu-bar menu, Blur card) on, the windows of every app except the frontmost one, and the desktop, are blurred; the frontmost app's windows that are in front of all others stay sharp. The Amount slider sets the amount of blur, and the Grayscale chip also removes the color of the blurred windows, for both. It is turned on and off for each desktop (Space) separately; tapping ⌘, then holding it again and pressing B (⌘⌘B), in any app, turns it on and off for the current desktop; a single ⌘B still reaches the app (Bold, Show Bookmarks). ⌘⌘+ and ⌘⌘- (tap ⌘, then hold it again and press + or -, main keyboard or keypad) increase and decrease the blur amount (pressed twice quickly: sets it to the maximum or minimum), and turn the blur on for the current desktop if it is off. Full-screen windows are not blurred, and nothing is blurred while Mission Control, App Exposé or Show Desktop is showing. Neither blur covers the menu bar or the Dock.

## Dock previews

With Dock Previews (menu-bar menu, Dock card, on by default) on, resting the pointer on a running app's Dock icon shows its windows next to the icon: a snapshot of each, its title, and the tabs of windows that have a tab bar (Finder, Terminal, Safari, Firefox, and other apps with standard tabs). Tabs that are not shown in the window, as in Firefox's sidebar when it is hidden or collapsed to icons, are left out. Clicking a window brings it to the front, switching Space if needed; clicking a tab selects it first. The close button (the system's red window button) that appears on the window or tab under the pointer closes that window or tab. Resting the pointer on a tab title selects that tab in the app and shows its snapshot, since apps draw only the selected tab; when the preview closes without a click, each window goes back to the tab it had. Minimized windows are listed after the others and are restored when clicked. Preview Size (chips in the same card) sets the snapshot size.

Snapshots need Screen Recording access (System Settings › Privacy & Security › Screen Recording), asked for when previews are first turned on; without it, previews show the app icon in place of each snapshot. Minimized windows and windows of a hidden app show their last snapshot, or the app icon if none was taken yet.

## Default settings

All settings are in the menu-bar menu.

| Setting | Default |
|---|---|
| **⌘⇥ Switcher** | On |
| Each Window Separately | On |
| Apps Without Windows | Off |
| Window Previews | Off |
| Selected Preview | M (320 pt) |
| Other Previews | 60% |
| Apps per Row | Fit |
| **Dock Previews** | On |
| Preview Size | M (220 pt) |
| **Blur Background** | Off on every desktop |
| Blur Behind ⌘⇥ Switcher | On |
| Amount (slider) | 20 |
| Blurred Apps | Color |
| Launch at Login | Off |

The amount and Grayscale apply to both blurs.

## Limitations

- Event taps get no keystrokes while a password field has secure input on, so ⌘⇥ opens the built-in switcher then.
- Windows on other Spaces are found through private SkyLight calls (`CGSCopyWindowsWithOptionsAndTags`); a macOS update could change them. Dock previews also use private calls to focus a window (`_SLPSSetFrontProcessWithOptions`, `_AXUIElementGetWindow`) and to capture windows on full-screen Spaces, which ScreenCaptureKit cannot (`CGSHWCaptureWindowList`).
- Accessibility lists only the current Space's windows; Dock previews find windows on other Spaces by trying Accessibility element IDs through a private call (`_AXUIElementCreateWithRemoteToken`), as AltTab does.
- Firefox exposes its tab bar only to assistive apps, so on the first preview AppSwitcher turns on Firefox's accessibility support (`AXEnhancedUserInterface`, as VoiceOver does). It stays on until Firefox quits, which can make Firefox slightly slower and window managers animate its windows.

Logs: `log stream --predicate 'subsystem == "com.morrishoresh.AppSwitcher"'`
