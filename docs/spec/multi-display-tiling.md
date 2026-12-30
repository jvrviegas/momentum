# Functional Spec: Multi-display tiling

> Layer 2 — **draft branch behavior**, implemented but not accepted for release/merge. Automated/fake integration and isolated native-driver checks are not final two-display product QA. Update this file with any behavior change.

| | |
|---|---|
| **Area owner** | João |
| **Verification** | 2026-10-10: native integration tests; separate-Spaces/custom-SIP helper feasibility and fullscreen snapshot replay; 2026-10-12: 179 tests, 16 native coordinator checks and 19 owner-observed guarded-preview manual passes; unrestricted/compatibility limits remain; 2026-10-29: 205 tests and Release-build traces with a main-thread probe across animation, shortcut and unresponsive-app scenarios (MD-17 to MD-20); 2026-10-30: 221 tests including minimum-size layout, learning, set-aside and transfer cases (MD-22 to MD-31), and an agent-run live check with Slack, Terminal, Chrome, Xcode and a probe app on one display; 225 tests and an agent-run drag check with a two-window test app (MD-32, MD-33): quick drags swap 3 of 3, where before they were left floating, and a slow drag shows its targets just below the dragged window and swaps; owner accepted MD-22 to MD-33 on 2026-10-30 after using them in the installed build; 2026-12-30: 287 tests and an agent-run live check of MD-38 to MD-40 on one display with the shortcuts and by dragging the edge between two tiles; dragging a corner or an outer edge is covered by tests only; 2026-12-30: 295 tests and an agent-run live check of MD-43 to MD-46 on one display with one and two scratchpad windows |

## Overview

This worktree tiles normal windows on each logical display's visible Desktop independently. Keyboard focus can cross display edges, swaps remain local, and optional shortcuts transfer windows between displays. Desktop sending uses per-display ordinal order while Desktop switching continues to use macOS's global system shortcuts. Settings remain shared across displays; no monitor-specific persistence or automatic window move-back is introduced.

## Concepts

| Term | Meaning |
|---|---|
| Display/Desktop layout | One BSP tree and remembered focus for a logical display plus native Space ID |
| Eligible display | A connected logical display whose active Space is unambiguously mapped and normal, not fullscreen |
| Display order | Center x ascending, then center y ascending in global top-left coordinates; identity breaks exact ties |
| Confirmed transfer | Destination still exists and membership, AX geometry and WindowServer geometry agree for five consecutive samples |
| Shared Spaces | One active Space normalized across logical displays; live validation owner-skipped |

## Behaviors

### Layouts and motion

- **MD-01.** When multiple normal Desktop displays are mapped, Momentum maintains a separate layout for every display/Desktop pair, including two displays sharing the same Space ID.
- **MD-02.** When one layout's windows change, other layouts retain their tree order unless their own window membership or usable bounds change.
- **MD-03.** When separate Spaces are enabled, layouts use each display's active Desktop. With shared Spaces, a consistent shared snapshot is normalized onto every display; missing or conflicting mapping is left unmanaged rather than treated as the primary Desktop.
- **MD-04.** When layouts apply, each uses its own usable bounds with common point-based gap/padding settings, animation policy and Reduce Motion override. Each animated display owns its own native display link. A tick on a display that has switched Desktops or changed bounds is cancelled before it writes. A window that moves to another Space mid-animation stops receiving frames from the next tick: windows' Spaces are checked off the main thread, one frame behind. Programmatic layout writes are deferred while the left mouse button is held, except to make room for a tile being resized (MD-39).

### Focus, swaps and transfers

- **MD-05.** When directional focus has no local tiled neighbor, it selects a tiled window on another eligible display in that direction by edge distance, perpendicular alignment and stable ID. Directional focus does not wrap or target floating windows.
- **MD-06.** When a directional swap runs, it swaps only within the focused window's display/Desktop layout.
- **MD-07.** When a tiled previous/next-display transfer is confirmed, the window joins the destination's active layout, both affected displays reconcile, and focus follows. Layout state is not changed optimistically before verification.
- **MD-08.** When a display transfer runs, it wraps through eligible displays in physical center order. Empty normal Desktops are valid destinations; no other eligible display means no native request or frame/layout write.
- **MD-09.** When a tiled drag ends across displays, its center-based owner selects the destination; Momentum verifies membership/placement and inserts it rather than swapping across displays. Same-layout moved drops retain cursor-based swapping; same-layout resizes change the tiles (MD-39). Floating drops remain untiled and do not receive Momentum-driven focus changes.
- **MD-32.** When a tiled window is dragged with the mouse, Momentum outlines in the accent color where it can go: the other tiles in its layout and the tiling area of every other eligible display. It fills the place the window goes if released now, as MD-09 decides: the tile under the pointer, or the display that holds the window's center. Over the window's own tile, or wherever release puts it back, nothing is filled. The outlines sit just below the dragged window and let clicks through. They appear when macOS first reports the move, about 100 ms into the drag, and disappear on release. Resizes, floating windows and windows that float because they don't fit (MD-27) show none.
- **MD-33.** When macOS reports that a window moved or resized up to 300 ms after the left button was released, Momentum treats it as the end of a mouse drag (MD-09). macOS reports a drag only about every 110 ms, plus once just after release, so a quick drag is reported only after release. A report for a window Momentum is moving, or moved in the last 150 ms, is Momentum's own and never counts as a drag, whether the button is held or not.
- **MD-10.** When a floating/excluded-app window is sent with a display shortcut, it stays untiled; logical size and relative offset are preserved where possible, otherwise clamped/shrunk to destination usable bounds. Focus follows only after confirmation.
- **MD-11.** When a display disconnects, its animation state is discarded and windows reconcile wherever macOS relocates them. Its layouts follow their Desktops: macOS moves the Desktops to another display and keeps their Space IDs, and each layout's window order moves with its Desktop, so windows side by side don't swap places. A layout waits, like a hidden Desktop's, until a display shows its Desktop, and goes when its windows are gone. When more than one display lists a Desktop (shared Spaces), no layout is moved. Reconnect does not actively return windows to their former monitor.
- **MD-12.** When Send to Desktop N runs, N resolves the Nth normal Desktop on the focused window's display, excluding fullscreen entries. It does not switch Desktops, warp the cursor or follow focus into an inactive Desktop. System-shortcut Desktop switching retains macOS's global behavior.
- **MD-35.** When Send to Desktop N and follow runs, the window moves as in MD-12. Once macOS confirms the move, Momentum switches to that Desktop with macOS's shortcut and focuses the window. If the move fails, nothing switches; if the switch fails, the window stays where it was sent.
- **MD-36.** When Previous or Next Desktop runs, Momentum switches to the nearest Desktop that has a window (AI-11), wrapping around at the ends. From a fullscreen window, it counts from that window's place between the Desktops. Desktops past 9 have no shortcut and are skipped.
- **MD-37.** When displays have their own Desktops, MD-35 and MD-36 show an error and do nothing, because how macOS numbers Desktops across displays isn't verified.
- **MD-13.** When a display shows fullscreen or uncertain Space mapping, it is not a transfer/focus destination. Fullscreen, minimized, hidden and nonstandard source windows are not manipulated. Commands never automatically exit fullscreen or create/switch Desktops.
- **MD-14.** When an old configuration loads, both new display actions are unbound and old action registration priority remains unchanged. Settings/JSON can bind or explicitly clear `send-to-previous-display` and `send-to-next-display`; omitted defaults remain unbound. The same goes for `previous-desktop`, `next-desktop`, `send-and-follow-to-desktop-1` to `-9`, `move-divider-left` to `-down`, `rotate-split`, `toggle-scratchpad` and `send-to-scratchpad`.

### Minimum sizes

- **MD-22.** When Momentum resizes a window and the app keeps it larger than asked, Momentum remembers that width or height as the window's minimum size and lays the display out again. A size read after Momentum has started moving the window again, as a display change can make it do, doesn't count; the window is measured when that move ends. It doesn't keep animating a window toward a size its app refuses. While the window's top-left corner stays where Momentum put it, the window belongs to that display, even if its larger size reaches into another one.
- **MD-23.** When a window ends at most 8 pt larger than asked, as apps that size in steps do (Terminal rounds by about 3 pt at its default font), Momentum doesn't treat that as a minimum size.
- **MD-24.** When Retile runs, from the menu or the shortcut, Momentum forgets every remembered minimum size and measures again. It also makes the splits on the Desktops in view equal again. Minimum sizes are also forgotten when the window closes or Momentum quits. They are never saved.
- **MD-25.** When one side of a split needs more than half the space for its windows' minimum sizes, that side gets what it needs and the other side gets the rest. Splits whose windows fit keep their shares, which are equal until someone resizes them. Once a layout makes room, a window whose minimum size isn't known yet counts as needing 100 × 100 pt, so no tile shrinks to nothing. Focus, swaps, and drops use these tiles.
- **MD-26.** When the two sides of a split can't fit side by side at their minimum sizes but fit stacked, or the reverse, that split is laid out the other way. It returns to its own direction as soon as that fits again. The stored layout doesn't change.
- **MD-27.** When windows on a display still don't fit, Momentum tiles them in the order they joined that display's layout, and each window that doesn't fit with the windows before it floats. Usually that's the newest window. A window that floats this way keeps its size and moves to the center of the display's tiling area, or to its top or left edge where the window is larger than the area. After that it stays wherever people move it. Momentum doesn't change focus or window order.
- **MD-28.** When there's room again (a window closes or floats, the display grows, gaps change, or Retile measures smaller minimum sizes), windows that float because they didn't fit rejoin their place in the layout, oldest first.
- **MD-29.** When Toggle floating tiles a window, including one that floats because it didn't fit, that window takes priority: the newest other windows that don't fit float instead. If the window doesn't fit on its display even alone, it stays floating and Momentum beeps.
- **MD-30.** When a window is sent or dragged to a display where it doesn't fit, it moves to the center of that display's tiling area (MD-27) and floats there until there's room. A window larger than the destination's usable area can't be sent, and Momentum shows the move error (MD-16).
- **MD-31.** While any window on a visible Desktop floats because it doesn't fit, the Window Tiling panel says "Xcode floats until there's room to tile it." (the app's name) or "2 windows float until there's room to tile them." The message disappears when they rejoin.

### Resizing and rotating

- **MD-38.** When Move Divider Left, Right, Up or Down runs, the nearest divider in that direction moves 100 pt, whichever side of it the focused window is on. So Left makes a window on the right wider and one on the left narrower. Without a divider in that direction, nothing happens.
- **MD-39.** When the edge of a tile is dragged with the mouse, the divider at that edge follows, and the tiles behind it change size during the drag. A corner moves two dividers. After release the window takes its new tile. An edge that has no divider, at the side of the tiling area, snaps back, and so does one released within 8 pt of where it was.
- **MD-40.** When Rotate Split runs, the split around the focused window changes between side by side and stacked, and each side keeps its share. If the windows don't fit the other way, nothing changes.
- **MD-41.** When a divider moves, it stops where a window would get smaller than its minimum size, or than 100 pt while that isn't known. The other dividers around the window stay where they are, and tiles further away keep their shares. When an app refuses a size after release, the tiles are laid out again with what it needs (MD-22).
- **MD-42.** Shares belong to the layout: they stay when windows swap, when a Desktop is hidden and when the display's size changes, and a new window splits its tile in half. They are never saved.

### Scratchpad

- **MD-43.** When Send Window to Scratchpad runs, the focused window leaves the tiles and hides on the last Desktop of its display that isn't showing. macOS doesn't let Momentum hide another app's window completely, so it's visible to anyone who goes to that Desktop. A tile next to it gets the focus. While the scratchpad is open on this Desktop, the window joins it instead.
- **MD-44.** When Show or Hide Scratchpad runs while the scratchpad is hidden, its windows move to the Desktop in view, float over the tiles 40 pt inside the tiling area, and share that space like tiles. The tiles under them don't move. The window that had the focus last in the scratchpad gets it. With nothing in the scratchpad, Momentum beeps.
- **MD-45.** When it runs while a scratchpad window has the focus, the scratchpad hides and the window that had the focus before gets it back. When the scratchpad is open without the focus, it comes forward instead, because macOS can put tiles in front of floating windows. Leaving the Desktop hides the scratchpad too.
- **MD-46.** When a scratchpad window is sent to a Desktop or display, it leaves the scratchpad. Sending it to the Desktop it's on makes it a tile there. Toggle Floating, dividers and swaps don't act on scratchpad windows; Focus moves between them. A window that people move or resize stays that way until the scratchpad opens again or its windows change.
- **MD-47.** When Momentum quits or crashes, it forgets which windows are in the scratchpad. They stay where they are, on the last Desktop or the one in view, and are tiled there. On a display with one Desktop, the scratchpad shows an error and moves nothing.

### Errors and limits

- **MD-15.** When Desktop N is unavailable on the selected display, Momentum reports an error without sending the window. A same-Desktop command is a no-op.
- **MD-16.** When a request, frame write, closure, timeout or destination change prevents confirmation, Momentum reconciles actual state and shows a dismissible move error; it does not follow focus or assert successful transfer. Partial native changes cannot be promised to roll back atomically. No SIP change, synthetic drag or automatic Dock restart is performed.

### Responsiveness

- **MD-17.** When an app doesn't answer Accessibility, Momentum's main thread doesn't wait on it: each app's window reads, frame writes and focus run on that app's own queue, and registering for its notifications gives up after 40 ms and retries for about 10 seconds.
- **MD-34.** When an app with a Dock icon still isn't watched 10 seconds after it launched, Momentum starts watching it at its next layout refresh and tiles its windows. This covers a launch Momentum missed, as when Claude relaunched itself to update while the Mac slept, and an app that launched without a Dock icon and got one later. Each refresh lists the running apps for this, which costs about 9 ms of the main thread. Momentum logs each app launch it hears about, each app it starts watching late, and each app it gives up registering for, under the subsystem `com.joaoviegas.Momentum`.
- **MD-18.** When an app doesn't answer a window read within 100 ms, the layout updates without waiting for it: its windows keep their last known place instead of being removed and reinserted, and windows it reports once it answers are tiled then. That includes coming back to a Desktop: an app lists only the windows on the Desktop being shown, so a window no app reports keeps its place while it's still on that Desktop and still drawn. Closing it (including an app that closes a window by hiding it, as Slack, Teams and Granola do), moving it to another Desktop, or minimizing it still removes it. An app is read at most once at a time.
- **MD-19.** When an app applies frame writes slower than an animation runs, its windows skip intermediate frames and still receive the final frame; other windows' animations are unaffected.
- **MD-20.** When a window shortcut is pressed, it acts on windows read after the key press, in the order the shortcuts were pressed.
- **MD-21.** When Momentum writes window frames to an app whose enhanced Accessibility mode (`AXEnhancedUserInterface`, turned on by some assistive apps) is on, it turns the mode off for those writes and back on once the app's last write finishes. With the mode on, Chrome and other Chromium apps animate each write themselves, about 250 ms behind.

## Permissions

| Action | Requirements | Notes |
|---|---|---|
| Window/layout/focus commands | Existing Accessibility trust | Native startup waits for permission; injected test startup never starts observers |
| Display transfer | Accessibility, tiling enabled, mapped normal destination | Serialized against pending native moves and active drags |
| Send to Desktop | Accessibility and existing Desktop | Retains existing availability while automatic tiling is disabled |
| Keep Awake | Independent existing permission-free routing | Not changed by display commands |

## Integrations and side effects

- `WindowObserver` already supplies window, active-Space and screen-parameter events. Each refresh reconciles one snapshot of every observed app's windows, read off the main thread on a serial queue per app (`AXQueues`), which frame writes and focus share.
- Display links target their own screens. Invalidated/abandoned link proxies do not retain the manager.
- Native transfer reuses the unsupported bridged Space operation, then AX frame writes and independent WindowServer reads. Verification samples every 20 ms with a bounded timeout; small logical rounding is tolerated, not a different minimum size.
- Native move errors reuse the existing menu/Settings surface. New shortcuts have no defaults; no extra global hotkeys are registered automatically.

## Known gaps and quirks

- **T14 acceptance remains incomplete.** A same-agent code review and 16 targeted native coordinator checks passed on 2026-10-12; a subsequent 19-step owner-observed guarded-preview suite passed actual mouse/hotkey/UI/observer and physical-display checks. Unrestricted regular-app discovery/startup and the app-driven movement path remain unverified. Native CADisplayLink lifecycle was smoke-tested with virtual windows only, not live tiling of the owner's apps.
- Fully enabled SIP compatibility is unverified; owner approved implementation with that explicit gap. Do not ask users to disable SIP.
- Shared-Spaces live tests were skipped at owner's request, not passed. Conservative fixture-based shared normalization may leave unfamiliar native snapshots unmanaged.
- Mirroring-specific runtime inventory and final mixed-scale/refresh animation smoothness are unverified. Pure exact-frame mirror deduplication is not full mirroring QA.
- Applications can refuse resizing; a transfer that cannot settle to its requested usable placement reports failure rather than pretending it fit. Frame writes report success once submitted, so an app refusing a transfer's write surfaces as the confirmation timeout, not a refused-write error. A minimum size Momentum hasn't learned yet can still make a transfer time out.
- A window's first tiling can show a few moves, because a minimum size is only known after Momentum resizes the window once (MD-22).
- When Momentum starts, every window joins its display's layout at once, in the order macOS lists them, so the window that floats for lack of room (MD-27) isn't necessarily the newest.
- An app that lowers a window's minimum size while it's open keeps the larger tile until Retile or the window closes. Fixed-size windows that can't grow keep their size at the tile's top-left corner, leaving a gap; maximum sizes aren't handled.
- Inactive membership queries that lack evidence of closure retain layout entries; actual visible ownership reconciles on refresh.
- If Momentum quits while an app's frame writes are running, that app's enhanced Accessibility mode stays off until the app or the assistive app that enabled it turns it on again (MD-21).
- Prior MDF foundation-only unavailable/inert rules were superseded by this native integration. The proposal remains unarchived until acceptance.

Evidence: [validation record](../qa/multi-display-tiling-validation.md). Scope/decisions: [implementation plan](../plans/multi-display-tiling-implementation-plan.md); minimum sizes: [feature spec](../plans/window-minimum-sizes-feature-spec.md).
