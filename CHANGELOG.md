# Changelog

Notable changes to Momentum are documented here. Versions follow Semantic Versioning; `0.x` releases are early-stage and may change before stabilization.

## [0.12.0] - 2026-12-31

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- Connected apps can start, pause, resume and end Flow, and skip a break.
- Connected apps can see whether a Flow session or break is running and when it ends, so a status bar can show the time left. They get an event when a session or break starts, pauses, resumes or ends.
- Connected apps can turn automatic tiling off and on. `docs/spec/automation.md` describes the new commands.

### Compatibility

- Validation includes 300 automated tests and a live check of a development build with a connected app, on one display with 8 Desktops and partly disabled SIP. A Flow session was started, paused, resumed and ended, and tiling was turned off and on. Not yet checked live: a break, more than one display, and a built ZIP end to end.
- Apps you already allowed can use the new commands and see Flow without asking again. Settings › Advanced › Connected Apps lists them, and you can turn one off there.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.11.0] - 2026-12-30

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- A scratchpad for windows you only need now and then, like notes, a chat or a music player. Send Window to Scratchpad takes the focused window out of the tiles and hides it. Show or Hide Scratchpad brings the scratchpad's windows up large over the tiles of any Desktop, and hides them again. The tiles under them don't move.
- Leaving the Desktop hides the scratchpad too. To take a window out of the scratchpad, send it to a Desktop or display.
- Both shortcuts are unbound until you set them in Settings › Keyboard Shortcuts › Other, so none of your current shortcuts change.
- Connected apps can use the scratchpad too. `docs/spec/automation.md` describes the new commands.

### Fixed

- Resizing a tile no longer squeezes a narrow tile further away to less than 100 points. This could happen until Momentum had learned a window's minimum size.

### Compatibility

- Validation includes 296 automated tests and a live check of the scratchpad in a development build, on one display with 8 Desktops and partly disabled SIP. The narrow-tile fix is covered by automated tests only. Not yet checked live: more than one display, a scratchpad window whose app refuses its size, and a built ZIP end to end.
- macOS doesn't let Momentum hide another app's window completely. Hidden scratchpad windows are on the last Desktop of their display that isn't showing, and you see them if you go there. Previous and Next Desktop don't count them.
- The scratchpad needs a display with at least two Desktops.
- Momentum doesn't save what is in the scratchpad. When it quits, those windows stay on the Desktop they're on, and become normal tiles there when it starts again.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.10.0] - 2026-12-30

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- Drag the edge between two tiles to resize them. The tiles on the other side make room while you drag, and a corner resizes in both directions.
- Move Divider Left, Right, Up and Down resize the focused window's tile from the keyboard, 100 points at a time.
- Rotate Split changes the focused window and its neighbor between side by side and stacked.
- These shortcuts are unbound until you set them in Settings › Keyboard Shortcuts › Resize Tiles, so none of your current shortcuts change.
- Connected apps can move a divider and rotate a split too. `docs/spec/automation.md` describes the new commands.

### Changed

- A tile you resize with the mouse now keeps its new size instead of snapping back. An edge at the side of the tiling area still snaps back, because there is no tile behind it.
- Retile also makes the tiles on the Desktops you can see equal again. Use it to undo your resizing.

### Compatibility

- Validation includes 287 automated tests and a live check of a development build on one display with partly disabled SIP, covering the new shortcuts, dragging the edge between two windows, and Retile. Dragging a corner, an outer edge that snaps back, and an app that refuses to shrink are covered by automated tests only. Not yet checked live: more than one display, and a built ZIP end to end.
- A tile stops shrinking at its window's minimum size, or at 100 points while Momentum doesn't know that size yet.
- During a fast drag, the neighboring tile can trail behind the edge. The gap is exact again once you release.
- Tile sizes are not saved, so tiles are equal again after Momentum restarts.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.9.0] - 2026-12-30

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- Previous and Next Desktop switch to the nearest Desktop that has a window, skip the empty ones and wrap around at the ends.
- Send to Desktop N and follow sends the focused window to a Desktop, then switches there and keeps the window focused. The existing Send to Desktop N still leaves you where you are.
- These shortcuts are unbound until you set them in Settings › Keyboard Shortcuts › Desktops, so none of your current shortcuts change. Like the other switching shortcuts, they need macOS's "Switch to Desktop N" shortcuts turned on.
- Connected apps can run these actions, send the focused window to a Desktop with or without following it, and see which Desktops have windows. A status bar can use that to leave out the empty ones.
- A connected app can have Momentum outline the focused window in a color and width the app chooses. The outline goes when the app removes it, disconnects, quits or crashes. `docs/spec/automation.md` describes the new commands.

### Compatibility

- Validation includes 274 automated tests and a live check of a development build on one display with 8 Desktops and partly disabled SIP, covering the new actions, the list of Desktops with windows and the outline. Not yet checked live: more than one display, starting from a fullscreen window, the outline while dragging a window with the mouse, and a built ZIP end to end.
- When each display has its own Desktops, Previous and Next Desktop and Send to Desktop N and follow show an error and do nothing, because how macOS numbers Desktops across displays isn't verified.
- Previous and Next Desktop skip Desktops past 9, because macOS has no shortcut for them.
- The outline uses two more private macOS functions, which may stop working after a system update.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.8.0] - 2026-12-30

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- Other apps on your Mac, like a status bar or a script, can now work with Momentum if you allow them. An allowed app can see your displays and Desktops and follow their changes, switch Desktops, float and retile windows, turn Keep Awake on and off, and keep space free at the edge of a display. `docs/spec/automation.md` describes how to connect.
- Momentum asks once for each app and recognizes it by its code signature. Settings › Advanced › Connected Apps lists every app that asked, where you can turn one off or remove it. Doing so disconnects it at once.
- Space an app keeps free goes back to your windows when that app quits or crashes.

### Compatibility

- Validation includes 261 automated tests and a live check on one display with 8 Desktops, covering the permission alert, state, events, Desktop switching, floating, retiling and reserved space. Turning Keep Awake on and off from another app is covered by automated tests only. The interface has not yet been run with more than one display or end to end on a built ZIP.
- An app without a signing certificate counts as a new app after every build, so Momentum asks about it again.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.7.6] - 2026-11-25

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- An app that Momentum missed when it launched is now tiled. Claude desktop relaunches itself to install updates, often while the Mac sleeps, and after such a relaunch Momentum could stop tiling it until Claude or Momentum restarted. Quitting Claude didn't help while one of its installed artifact apps was open, because Claude then keeps running out of sight. At each layout update, Momentum now starts watching any app with a Dock icon that it still isn't watching 10 seconds after the app launched. This also covers apps that launch without a Dock icon and get one later.

### Changed

- Momentum now writes to the system log each app launch it hears about, each app it starts watching late, and each app it gives up watching. Read it with `log show --predicate 'subsystem == "com.joaoviegas.Momentum"'`.

### Compatibility

- Validation includes 239 automated tests and a live check with a test app that gets its Dock icon 3 seconds after launch: this build tiled it about 12 seconds after launch, where 0.7.5 never did. It has not yet been run against a real Claude relaunch during sleep or end to end on a built ZIP.
- Each layout update now takes about 9 ms more of Momentum's main thread, to list the running apps.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.7.5] - 2026-11-12

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- Unplugging a monitor no longer leaves one of two side-by-side windows floating while the other fills the Desktop. As the windows shrank to fit the smaller screen, Momentum could read a window's size while it was still moving it, and took that size as the window's minimum size. A window learned this way as taller than the whole screen, like Chrome after an unplug, could no longer be tiled at all. Momentum now ignores a size read after it has started moving the window again, and measures the window when that move ends.

### Compatibility

- Validation includes 239 automated tests, among them a replay of the unplug where windows report their frames as of an earlier reload. It has not yet been run against a real monitor unplug or end to end on a built ZIP.
- During a display change, a window can still briefly jump back and animate into its tile again.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.7.4] - 2026-11-05

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- Clicking an app in the Dock whose window is on another Desktop no longer switches there and straight back. This happened when the macOS Switch to Desktop shortcuts used the same keys as Momentum's Switch to Desktop bindings, such as ⌘1–8 for both: each press switched Desktops twice, once in macOS and once from Momentum, and the Dock could then keep returning to that Desktop after later switches until the next keyboard switch. Momentum now lets macOS handle such a press and sends the shortcut itself only if macOS ignores it, so the Dock restart after an ignored switch still works. When the keys differ, Momentum's own press now lasts 30 ms, like a real one.

### Compatibility

- Validation includes 238 automated tests, among them a binding that matches the macOS shortcut and a press that is sent again only when macOS ignores it. On the owner's Mac, no Dock click bounced in about 1 hour 40 minutes of use (116 keyboard switches, 13 Dock clicks), where 5 bounce episodes happened in the 80 minutes before, and ⌘N switches started within a few milliseconds of the key press. It has not yet been run end to end on a built ZIP.
- Momentum checks the macOS shortcut at each press, so changing it in System Settings takes effect without restarting Momentum.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.7.3] - 2026-11-03

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- A window its app closed by hiding it, like Granola, Slack and Teams do, no longer keeps its tile. Since 0.7.1, Momentum kept a window no app had reported for as long as it was on its Desktop, which also kept the hidden one, so half the screen stayed empty while the other windows crowded the rest. Such a window now keeps its place only while it's still drawn.

### Compatibility

- Validation includes 236 automated tests, among them a window its app hid without destroying it, and a check on the owner's Mac that the hidden Granola window isn't drawn while Slack, Teams and windows on other Desktops are. It has not yet been run end to end on a built ZIP.
- When Momentum starts, windows still tile in the order macOS lists them, so side-by-side windows can swap after a relaunch.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.7.2] - 2026-11-03

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- Windows side by side, like Slack and Teams, no longer swap places when you plug a monitor in or out. macOS moves your Desktops to the other display, and Momentum used to throw away their layouts and rebuild them in the order the apps answered. Each layout now moves with its Desktop and waits for it while macOS finishes the move.

### Compatibility

- Validation includes 235 automated tests, among them the sequence logged on the owner's Mac, where the Desktops reach the new display about a second after the old one disappears. It has not yet been run against a real monitor change on a built ZIP.
- When Momentum starts, windows still tile in the order macOS lists them, so side-by-side windows can swap after a relaunch.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.7.1] - 2026-11-02

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- Windows side by side, like Slack and Teams, no longer swap places when you return to their Desktop after a while. Momentum used to empty that Desktop's layout when the apps hadn't answered yet, then rebuild it in the order they answered. A window no app has reported yet now keeps its place until it does.

### Compatibility

- Validation includes 228 automated tests and a live check on the owner's Desktops: with Slack on the left and Teams on the right, the 0.7.0 build swapped them on return and this one left them in place.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.7.0] - 2026-10-30

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- Windows that can't shrink to fit their tile, like Slack, Chrome, and Xcode, get room from their neighbors instead of overlapping them. Momentum learns each window's minimum size from the size its app keeps, and a split stacks its windows while side by side doesn't fit.
- A window that still doesn't fit floats at the center of the display until there's room, then rejoins the layout. The Window Tiling panel says which window floats, Toggle floating gives a window priority, and Retile measures minimum sizes again.
- While you drag a tiled window, outlines show the tiles and displays it can go to, and the place it lands on release is filled.

### Fixed

- A quick drag onto another tiled window now swaps the two. Before, the dragged window stayed where it was dropped, on top of its neighbor.

### Compatibility

- Validation includes 225 automated tests, agent-run checks with Slack, Terminal, Chrome, Xcode, and test apps, and owner use of the installed build.
- Minimum sizes are learned while Momentum runs and never saved. Several new windows at once can move a few times before they settle.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.6.4] - 2026-10-29

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Changed

- An app that stops responding no longer delays tiling for every other app. Momentum waits at most 100 ms for an app's windows, down from a second, and tiles any new windows of a busy app once it responds.

### Compatibility

- Validation includes 205 automated tests and Release-build traces with apps frozen at launch and while tiled.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.6.3] - 2026-10-29

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Changed

- Tiling animations keep a steadier frame rate. Each frame now takes a fraction of a millisecond, down from up to 39 ms, so fewer frames arrive late, especially on 120 Hz displays.
- A window moved to another Desktop while it's animating stops one frame later than before. Switching Desktops or changing displays still stops the animation at once.

### Compatibility

- Validation includes 205 automated tests and Release-build traces of animations, shortcuts, and unresponsive apps.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.6.2] - 2026-10-29

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- Chrome and other Chromium-based apps no longer lag behind tiling animations when another app has turned on their enhanced accessibility mode. Momentum turns that mode off while it moves their windows, and back on afterwards.

### Compatibility

- Validation includes 205 automated tests and frame-by-frame measurement of a Chrome window while apps open and close beside it.
- If Momentum quits while it's moving an app's windows, that app's enhanced accessibility mode stays off until the app that enabled it turns it on again.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.6.1] - 2026-10-29

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Fixed

- Momentum no longer freezes while another app is busy or slow to launch. The menu bar, shortcuts, and tiling could stop responding for a second or more at a time.
- Window animations stutter much less, especially with several windows or apps that are slow to resize. Each app's windows now update independently, and a slow app skips frames instead of holding up the others.
- When an app briefly stops responding, its windows keep their places in the layout instead of the other windows filling their space.

### Changed

- When an app refuses to move a window sent to another display, the error now says macOS didn't confirm the placement, rather than that the app refused.

### Compatibility

- Validation includes 205 automated tests and Release-build traces with a main-thread responsiveness check across animation, shortcut, and unresponsive-app scenarios. A locally installed build was checked with real move and focus shortcuts.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.6.0] - 2026-10-29

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- Flow, a focus timer in the menu bar. Choose a session of 15 to 90 minutes, then pause, resume, or end it. A skippable break of 5 to 20 minutes follows each completed session.
- A notification tells you when a Flow session or break ends. Momentum asks for notification permission the first time you start Flow.
- Flow can keep your Mac awake during sessions. It stops only the Keep Awake session it started, so a session you started yourself stays as it was.
- The menu bar shows Flow's state and minutes left, and VoiceOver reads them.
- Settings has a Flow page for session and break durations, breaks, Keep Awake, and notification status.
- Optional “Start or pause Flow” and “End Flow” keyboard shortcuts.
- The menu-bar popover and the Settings sidebar show Momentum's version.

### Changed

- A new Liquid Glass app icon adapts to the light, dark, tinted, and clear icon styles.
- The menu-bar popover is organized into Flow, Keep Awake, and Window Tiling panels, with Settings, Check for Updates, and Quit as labeled buttons.
- Errors and warnings share one style: an orange warning symbol with readable text.
- When all three attempts to switch Desktops are ignored, Momentum now restarts the Dock automatically and switches again. This may restore minimized windows. If the restart fails, the manual “Restart Dock…” recovery remains.

### Fixed

- The “Restart Dock…” confirmation stays inside the popover, so the popover no longer closes before you can answer.
- Tiling responds to window changes immediately instead of after a short delay, without interrupting running animations.
- Settings opens without a focused text field or selected text, and page descriptions line up with the settings below them.

### Compatibility

- Validation includes 203 automated tests. Flow also passed agent-verified UI and accessibility checks, plus owner-confirmed notification, sleep/wake, VoiceOver, and keyboard checks.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.5.0] - 2026-10-12

Early-stage prerelease with a development-signed app ZIP for local testing. It is not Developer ID-signed or notarized; automatic-update delivery is not validated.

### Added

- Settings now has dedicated Layout, Floating Apps, Keyboard Shortcuts, Keep Awake, and Advanced pages, with a persistent sidebar and remembered selection.
- Preferred Keep Awake duration and mode can be changed in Settings for the next session, without altering a running session.

### Changed

- Keyboard shortcuts are grouped by focus, window movement, Desktops, displays, and other actions. Desktop limitations and keyboard-layout guidance are available in expandable disclosures.
- Settings uses a compact native split-view layout without a sidebar toggle, focused page descriptions, contextual warnings, permission links, and immediate saving.
- Floating-app settings include empty-state guidance, accessible removal controls, and whitespace trimming for manually entered bundle identifiers.

### Compatibility

- Validation includes 182 automated tests and runtime accessibility checks confirming the sidebar toggle is absent on all five Settings pages.
- Existing native Desktop API, SIP, and multi-display validation limitations remain unchanged.
- The downloadable ZIP is a development build for testing, not a notarized installer or a signed Sparkle update.

## [0.4.0] - 2026-10-12

Source-only prerelease; a Developer ID-signed, notarized installer is not yet available.

### Added

- Independent tiling layouts for each display and native Desktop, with per-display usable bounds and animation pacing.
- Directional keyboard focus across display edges while window swaps stay on the current display.
- Optional previous/next-display shortcuts with wrapping, verified placement and focus following. Floating windows remain floating and fit within the destination's usable area.
- Dragging a tiled window across displays inserts it into the destination layout after release. Disconnect/reconnect follows macOS's relocation without actively restoring windows to their former monitor.

### Changed

- Send to Desktop N now targets the Nth normal Desktop on the focused window's display. Fullscreen destinations are excluded; per-display sending order may differ from macOS's global switching shortcut labels.
- Native display transfers wait for stable Space membership and matching Accessibility/WindowServer geometry before following focus. Failed or partial moves reconcile actual state and report a dismissible error.
- Spacing and animation settings remain shared across displays, with Reduce Motion support and no programmatic layout writes during a mouse drag.

### Fixed

- Desktop-switch recovery now requires explicit confirmation before restarting the Dock; an ignored shortcut never automatically restarts it or restores minimized windows.

### Compatibility

- Validation includes 179 automated tests, 16 targeted native coordinator checks and 19 owner-observed manual checks in a fixture-restricted preview on macOS 27.0.1 with mixed-refresh displays.
- Unsupported native Space APIs may break after macOS updates. The test host already had custom/partially disabled SIP; fully enabled SIP compatibility remains unverified. This is not a recommendation to disable SIP.
- Shared-Spaces live tests were skipped at the owner's request. Mirroring, unrestricted regular-app/startup behavior and app-driven inter-display movement remain unverified.
- This prerelease is source only; it does not provide an installer or validate automatic-update delivery.

## [0.3.1] - 2026-10-07

Source-only prerelease; a Developer ID-signed, notarized installer is not yet available.

### Fixed

- Desktop switching recovers when the macOS Dock stops responding to the “Switch to Desktop N” shortcuts, such as after waking with the lid closed or connecting a display. When a switch is ignored, Momentum restarts the Dock once and switches again. A restart is allowed once per launch, wake, or display being connected or disconnected.

### Compatibility

- The first switch after the Dock gets stuck takes about 2 seconds, and the Dock briefly restarts.
- Verified on macOS 27.0.1 after a lid-closed wake and after reconnecting a monitor.

## [0.3.0] - 2026-10-06

Source-only prerelease; a Developer ID-signed, notarized installer is not yet available.

### Added

- Keep Awake sessions with system-only or system-and-display idle-sleep protection, independent of tiling and its permissions.
- Remembered durations from 15 minutes to 8 hours or Until stopped, with +15/+30/+60 minute extensions and silent timed expiry. Elapsed sleep counts toward deadlines; relaunch always starts inactive.
- A bold Charged menu-bar icon with a rounded-up minutes indicator, plus an optional configurable Toggle Keep Awake shortcut.

### Changed

- The menu bar now opens a compact native popover with an on/off Keep Awake switch, mode/duration controls, inline errors and Retry. Existing tiling, Settings, update and Quit controls remain available.

### Fixed

- Permission guidance now uses macOS 27's Device Control and Data Access pane name.

### Compatibility

- Keep Awake uses public idle-sleep assertions and does not override explicit Sleep, lid-close, locking or critical-battery protections.
- Validation includes 93 automated tests, native lifecycle/error-UI checks and owner-confirmed manual checks. VoiceOver testing was explicitly skipped by the owner; unsafe battery exhaustion was not performed.
- Existing unsupported native Desktop-move/SIP limitations remain unchanged.

## [0.2.0] - 2026-10-06

Source-only prerelease; a Developer ID-signed, notarized installer is not yet available.

### Changed

- Sending a window to another Desktop now uses a direct native move instead of simulated title-bar dragging. The cursor stays put and the current Desktop remains visible.
- Sending no longer requires the system's "Switch to Desktop N" shortcuts. Those shortcuts are still needed for Desktop switching.

### Fixed

- Window layouts are updated only after macOS confirms the move. Failed moves leave the layout intact and report an error in the menu and Settings.
- Desktop destinations follow Mission Control order and exclude fullscreen Spaces.

### Compatibility

- Native moves use an unsupported private macOS API and may require changes after system updates.
- Verified on macOS 27.0.1 with SIP already partially disabled; fully enabled SIP has not been verified on that build.

## [0.1.0] - 2026-10-06

Initial public prerelease. Available as source; a Developer ID-signed, notarized installer is not yet available.

### Added

- Automatic BSP window tiling on the main display, with separate layouts for native macOS Desktops.
- Configurable shortcuts for focusing and swapping windows, toggling floating mode, retiling, and switching or sending windows to Desktops.
- Layout settings, floating-app exclusions, and live-reloaded JSON configuration.
- Animated tiling transitions with display-synchronised frame pacing, fewer Accessibility writes, and velocity-preserving interruption.
- An animation toggle and optional Momentum-only Reduce Motion override that leaves the system preference unchanged.

### Fixed

- More reliable handling of tiling suspension, hidden windows, duplicate shortcuts, and configuration reloads.
- Safer native Desktop moves and user drag/resize handling.
