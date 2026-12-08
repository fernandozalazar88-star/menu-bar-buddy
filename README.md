# Menu Bar Buddy

Personal macOS menu-bar utility (no Dock icon, `LSUIElement`).

- Menu bar label: battery % + short time (compact text — a wider
  icon+text label does not fit between the notch and the system
  status icons on this Mac, and macOS hides it entirely).
- Click the menu-bar item for a dashboard popover: date/time,
  battery % + status + time remaining (only when the system
  reliably provides it), storage total/free, RAM total/available,
  uptime. Refresh and Quit buttons; the popover also has
  "Show Dashboard" to open the same content as a normal window.
- System info re-reads every 30 seconds; the clock ticks every second.
- Battery via IOKit `AppleSmartBattery`; RAM available via
  `host_statistics64`; unknown values show a friendly placeholder.

## Build (no Xcode needed)

```sh
./build-app.sh
```

Compiles with `swiftc` (arm64, macOS 14.0 target), ad-hoc signs
`dist/MenuBarBuddy.app`, verifies with `codesign`/`plutil`, and
makes `MenuBarBuddy.zip` with `ditto`. No icon file in v1 (generic
icon). Personal local build only — not App Store signed/notarized.

## Open

Double-click `dist/MenuBarBuddy.app` (or copy it to Applications).
It lives in the menu bar at the top-right; there is no Dock icon.
If macOS warns on first open after a download/move:
right-click the app → Open → Open.

For testing, the dashboard window can be opened directly:

```sh
open dist/MenuBarBuddy.app --args --show-dashboard
```

Normal launches (no argument) stay menu-bar-only.
