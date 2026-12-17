# Search Status Menu

Search the apps and controls on the right side of the macOS menu bar from
Raycast. Press Return to open the selected item. Press Command+Return to open
its alternate or context menu when the app provides one.

Search matches the status item's title, its app name, and its bundle identifier.
An item titled "waveform" from Dictator therefore appears when you search for
"Dictator".

The command scans the menu bar each time you open it or press Command+R.
You can search and open items as soon as their app responds. The extension
remembers which apps had menu items and checks those first. It still checks
the other running apps on every scan.

The extension uses a small Swift helper because Raycast's TypeScript API does
not expose other apps' status items. The helper finds them through the macOS
Accessibility API and activates them with `AXPress`. It only falls back to a
freshly resolved right-click when an item does not expose a context-menu action.

This project was forked from the
[Search Status Menu extension](https://github.com/loudoguno/raycast/tree/main/extensions/Search_Status_Menu)
in the `loudoguno/raycast` repository.

## Run locally

You need Raycast, Node.js, npm, Swift, and the Xcode command-line tools.

```sh
git clone git@github.com:floydnant/raycast-extension-search-status-menu.git
cd raycast-extension-search-status-menu
npm install
npm run build-helper
npm run dev
```

Raycast will register the local extension when `npm run dev` starts. You can
stop the development process after the command appears in Raycast.

On first use, allow Raycast under System Settings, Privacy & Security,
Accessibility. Then run "Search Status Menu" again. Assign the command a hotkey
or a short alias such as `mb` in Raycast Settings.

## Limits

- The scanner waits up to one second per Accessibility request. If an app
  was busy, press Command+R to try again.
- Control Center may appear as one item rather than separate Wi-Fi, Bluetooth,
  and Sound controls.
- Right-click support depends on what each app exposes to Accessibility.
- Menu bar managers can remove hidden items from the Accessibility tree. Those
  items cannot be listed until the manager reveals them.
