# Architecture

What it should look like and do is in [DESIGN.md](DESIGN.md). This file is how to build it.

## Layers

1. **App shell**: agent app (`LSUIElement`), a menu bar item (Settings, Pause Islet, Quit), launch
   at login via `SMAppService`.
2. **Notch window**: one borderless, non-activating `NSPanel` at the top centre of the built-in
   display, sized to the largest shape (expanded panel) and transparent outside the island. It sits
   above the menu bar, joins all Spaces and shows over full-screen apps
   (`canJoinAllSpaces`, `fullScreenAuxiliary`, `stationary`, `ignoresCycle`). Clicks outside the
   island shape must pass through to the menu bar and apps below: toggle `ignoresMouseEvents`
   based on whether the pointer is inside the current shape. Hosts SwiftUI via `NSHostingView`.
3. **Notch geometry**: from `NSScreen`: notch height = `safeAreaInsets.top`; notch x-range =
   between `auxiliaryTopLeftArea.maxX` and `auxiliaryTopRightArea.minX`. Recompute on
   `NSApplication.didChangeScreenParametersNotification`. No built-in notched display (lid closed):
   hide the island.
4. **Layout check**: decides wings vs chin (see DESIGN.md "Menu bar width check"). Inputs: AX menu
   bar frames of the frontmost app, and status-item window bounds from `CGWindowListCopyWindowInfo`.
5. **Island state machine**: one `@Observable` store holding the current presentation
   (closed / peek / wings(content) / chin(content) / scan / expanded(page)), the priority queue of
   short events, the "media hidden" flag, and timers for auto-dismiss.
6. **Island shape and views**: one custom `Shape` with animatable stem/body dimensions and inner
   curves; content views per feature, each with a wings and a chin variant.
7. **Modules** (each isolated; publishes events/state to the store):
   - `Media`: now playing info and commands.
   - `Power`: battery level, charging state, time to full/empty (IOKit power source notifications).
   - `Levels`: volume/mute/brightness keys, setting volume and brightness, output devices.
   - `Lock`: screen lock/unlock notifications (`com.apple.screenIsLocked` / `screenIsUnlocked` via
     `DistributedNotificationCenter`).
   - `FaceUnlock`: camera capture (built-in camera only), face match, liveness (challenges, `FacePulse` light
     check drawn by `FaceGlow` and sized by `Support/AmbientLight`, `SpoofCheck` MiniFASNet model in `Models/AntiSpoof.mlpackage`), Keychain password, typing it into the lock
     screen.
   - `Notifications`: `NotificationWatcher` observes Notification Center's banner windows (`AXObserver`), moves each one
     off screen, reads it and hands it to the store; the card's Show / Close press the banner's own actions.
   - `Timer` (2.0): `TimerCenter.shared` runs the one countdown (saved in UserDefaults, so it survives a relaunch) and
     hands `TimerState` to `IslandStore.setTimer`; `TimerIntents.swift` has the App Intents (Start, Pause or Resume,
     Cancel) and `PeninsulaShortcuts`, which put them in Spotlight, Shortcuts and Siri. Views in `Views/TimerViews.swift`.
   - `Search`: `SearchIndex` (apps from the app folders, Shortcuts through `/usr/bin/shortcuts`, System Settings
     pages, files from the Spotlight index through `NSMetadataQuery`), `SearchModel` (sections, ranking, keys) and
     `SearchShortcut` (the Carbon hot key, Spotlight's own shortcut from `com.apple.symbolichotkeys`, the hand-off).
     The panel's key monitor (`NotchController`) sends keys to `IslandStore.handleKey`.
8. **Gestures**: two-finger swipes are `scrollWheel` events delivered to the panel while the pointer
   is over it; use precise deltas and the gesture phase, with a threshold (≈40 pt) per gesture.
9. **Settings**: a small SwiftUI window: launch at login, permissions status, face unlock setup.
10. **Menu bar battery** (1.5): `AppDelegate` draws the status item as the pill or as a battery
    (`MenuBarBattery`), redrawn whenever `PowerMonitor.state` changes. Its click opens `BatteryStatsPanel` (a
    borderless panel under the icon showing `BatteryStatsView`) or the island's control center. `PowerMonitor` owns a
    `BatteryHistory` (a day of samples in Application Support, gaps filled from `pmset -g log`) and reads the battery
    temperature and the live power figures from the SMC (`SMCSensors`) with the other details. Every battery Islet
    draws takes its proportions from `BatteryMetrics` (`BatteryBody` in SwiftUI, `MenuBarBattery` in AppKit).

11. **Mac Stats** (1.7): `Modules/MacStats`. `MacStats.shared` (`@Observable`) reads every 2 s while started, through
    `MacStatsSampler` (an actor owning the readers, which keep their last reading to work out rates): CPU ticks per
    core (`host_processor_info`), memory (`host_statistics64`, pressure from `kern.memorystatus_vm_pressure_level`), the
    GPU (`IOAccelerator` statistics, per-app GPU time from its user clients), CPU/GPU/Neural Engine watts (IOReport
    "Energy Model", linked with `-lIOReport`), temperatures and fans from the SMC (`SMCSensors.allKeys`, listed once),
    and the busiest apps (`ps`) only while a page shows them. It keeps 10 minutes of `MacStatsPoint`s for the graphs.
    Fan control: `FanControl` (app) registers `IsletFanHelper`, a launch daemon in the app bundle
    (`Contents/MacOS/IsletFanHelper`, plist in `Contents/Library/LaunchDaemons`), with `SMAppService.daemon`, and talks
    to it over XPC (`Sources/Shared/FanHelperProtocol.swift`); each side checks the other's code signature (team and
    identifier). The helper runs as root, is the only thing that writes the SMC, and gives the fans back on its own
    (RESEARCH.md "Mac Stats"). `FanProfiles` (2.0) sits on top: Automatic, Quiet (Energy Mode Low Power through
    `PowerModeController`), Cool (the helper's own curve, `setCool`) and Manual, and puts Energy Mode back when it
    changes profile or the app quits; the fans' section of the Temperature & Fans page is `FansSection`.
    `MacStatsStatusItem` draws the menu bar item
    (`MacStatsMenuBar`, with the fan as a turning layer, `FanSpinView`) and opens `MacStatsView` in a `MenuBarPanel`,
    the drop-down window the battery stats use too. `ProcessNames` groups processes into app rows.

## Folder layout

```
Sources/Islet/
  App/          entry point, app delegate, menu bar item, battery stats panel
  Notch/        panel, geometry, layout check, island shape, state store
  Modules/      Media/, Power/, Levels/, Lock/, FaceUnlock/, Shazam/, MacStats/
  Views/        compact (wings/chin) and expanded views, face scan view
  Settings/
  Support/      design tokens, helpers
Tests/IsletTests/
```

## Permissions

| Permission            | Needed by                                   | Without it                    |
|-----------------------|---------------------------------------------|-------------------------------|
| Accessibility         | menu width check, media/volume key tap, typing the password | chin only; no key HUD; no face unlock |
| Camera                | face unlock                                 | no face unlock                |
| Input Monitoring      | possibly for the key event tap (verify)     | no volume/brightness HUD      |

Add `NSCameraUsageDescription` to the Info.plist (in `project.yml`).

## Principles

- Modules are independent; one failing must not take down the rest.
- No network access except updates: the latest GitHub release, read from GitHub's public API with no account, when "Check for updates" is clicked and automatically (a minute after launch, then every 6 hours, re-checked after wake; can be turned off in Settings). Installing only ever starts from a click, and only if the update is signed by the same developer.
- CPU near zero when the island is closed: no timers or polling while idle; the layout check runs
  on events, not a loop.
- Face data and the stored password never leave the Mac.
