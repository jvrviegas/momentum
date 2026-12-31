# Functional Spec: Automation interface

> Layer 2 behavior, released in the 0.8.0 prerelease, with AI-11 to AI-14 added in 0.9.0, AI-15 in 0.10.0 and AI-16 in 0.11.0. AI-17 and AI-18 aren't released yet. Update this file with any behavior change.

| | |
|---|---|
| **Area owner** | João |
| **Verification** | 2026-12-28: automated tests with `nc` as a separate client process, including a denied, a crashed and an endless client. 2026-12-28: a live check on one display with 8 Desktops and partly disabled SIP covered the alert, state, events, Desktop switching, floating, retiling and edge reservations, including a crashed app. It found `switch-desktop` replying too early when Momentum and macOS share a shortcut; after the fix, a second run confirmed the reply comes once macOS has switched. Not yet run with more than one display. `toggle-keep-awake` and `keepAwake` are covered by automated tests only. 2026-12-30: 274 automated tests and a live check of AI-11 to AI-14 on one display with 8 Desktops and partly disabled SIP. 2026-12-31: 300 automated tests and a live check of AI-17 and AI-18 on one display. A break wasn't seen live |

## Overview

Other apps on the same Mac can read Momentum's displays and Desktops, whether Keep Awake is on and how Flow is going, get an event when they change, and send a few commands. Momentum doesn't depend on any of these apps, and the interface has nothing specific to one of them.

## Connecting

Momentum listens on `~/Library/Application Support/Momentum/automation.sock`. Send one JSON object per line and read one per line. This works from any language, and from a terminal:

```console
$ (echo '{"id":1,"method":"hello","params":{"version":1}}'; sleep 60; echo '{"id":2,"method":"state"}'; sleep 1) \
    | nc -U ~/Library/Application\ Support/Momentum/automation.sock
{"id":1,"result":{"version":1,"momentum":"0.7.6","methods":["hello","state","subscribe","switch-desktop","previous-desktop","next-desktop","send-to-desktop","toggle-float","move-divider","rotate-split","toggle-scratchpad","send-to-scratchpad","retile","toggle-tiling","toggle-keep-awake","toggle-flow","end-flow","reserve","outline"]}}
{"id":2,"result":{"tiling":"active","keepAwake":false,"flow":null,"displays":[{"id":1,"x":0,"y":0,"width":1512,"height":982,"showing":"desktop","desktopCount":4,"activeDesktop":2,"firstDesktopNumber":1,"occupiedDesktops":[1,2,4]}]}}
```

The pause leaves time to answer Momentum's question the first time. Allowing `nc` allows every script that uses it, so remove it again after trying this.

## Methods

| Method | Params | Result |
|---|---|---|
| `hello` | `version` (1) | `version`, `momentum`, `methods` |
| `state` | | The state |
| `subscribe` | | The state, then events |
| `switch-desktop` | `number` (1–9, as macOS numbers Desktops) | `{}` |
| `previous-desktop`, `next-desktop` | | `{}`. The nearest Desktop with a window |
| `send-to-desktop` | `number` (1–9, on the window's display), `follow` (false when left out) | `{}`. Acts on the focused window |
| `toggle-float` | | `{}`. Acts on the focused window |
| `move-divider` | `direction` (`left`, `right`, `up`, `down`) | `{}`. Resizes the focused window's tile |
| `rotate-split` | | `{}`. Acts on the focused window |
| `toggle-scratchpad` | | `{}`. Shows the scratchpad on this Desktop, or hides it |
| `send-to-scratchpad` | | `{}`. Acts on the focused window |
| `retile` | | `{}` |
| `toggle-tiling` | | `{}`. Turns automatic tiling off or on |
| `toggle-keep-awake` | | `{}`. Starts with the remembered duration and mode, or stops |
| `toggle-flow` | | `{}`. Starts, pauses or resumes a Flow session. During a break, starts the next session |
| `end-flow` | | `{}`. Ends the Flow session or skips the break |
| `reserve` | `display`, `edge` (`top`, `bottom`, `left`, `right`), `size` (0–200 points) | `{}` |
| `outline` | `color` (like `#7aa2f7`, sRGB) and `width` (1–8 points), or neither to remove it | `{}`. Outlines the focused window |

A reply has the request's `id` and either `result` or `error`. An error has a `code` and a `message` for people:

| Code | Meaning |
|---|---|
| `invalid-request` | The line isn't a request, or a param is missing or out of range |
| `unsupported-method` | This Momentum doesn't have the method. Check `methods` from `hello` |
| `unsupported-version` | This Momentum doesn't speak that version |
| `denied` | `hello` hasn't succeeded, or the app isn't allowed |
| `unavailable` | Momentum understood but couldn't do it now, for the reason in `message` |

An event looks like `{"event":"state","data":{…}}` and holds the whole state.

## State

| Key | Value |
|---|---|
| `tiling` | `active`, `paused`, or `needs-permission` |
| `keepAwake` | `true` while a Keep Awake session is active |
| `flow` | null while Flow is inactive |
| `flow.phase` | `session` or `break` |
| `flow.endsAt` | When it ends, in whole seconds since 1970, or null while the session is paused |
| `flow.pausedRemaining` | The whole seconds left of a paused session, or null while it runs |
| `displays[].id` | The `CGDirectDisplayID` |
| `displays[].x`, `y`, `width`, `height` | The display in points, from the top left of the main display |
| `displays[].showing` | `desktop`, `fullscreen`, or `unknown` |
| `displays[].desktopCount` | How many Desktops the display has, or null when unknown |
| `displays[].activeDesktop` | Which one it shows, from 1, or null in fullscreen and when unknown |
| `displays[].firstDesktopNumber` | What to add to `activeDesktop - 1` to get macOS's number for `switch-desktop`, or null when unknown |
| `displays[].occupiedDesktops` | Which of its Desktops have windows, counted like `activeDesktop`, or null when unknown |

## Behaviors

- **AI-01.** When Momentum runs, it accepts connections from the same macOS user only. This doesn't need tiling permissions.
- **AI-02.** When an app sends several requests, replies can arrive in another order. Match them by `id`.
- **AI-03.** When an app sends anything before `hello` succeeds, it's refused. `hello` with another version is refused without asking anyone.
- **AI-04.** When an app says `hello` for the first time, Momentum asks whether to allow it and remembers the answer. It recognizes the app by its code signature, not by a name the app gives. An app without a signing certificate counts as a new app after every build. Two connections from one app share one question. In the alert, Return does nothing and Escape means Don't Allow.
- **AI-05.** When an app isn't allowed, Momentum refuses it, disconnects it, and doesn't ask again. Turning an app off or removing it in Settings › Advanced disconnects it at once. Momentum asks again about a removed app.
- **AI-06.** When Momentum can't tell something, the state says null or `unknown`. `firstDesktopNumber` is known only while every display shares one list of Desktops, because how macOS numbers Desktops across displays isn't verified.
- **AI-07.** When a subscribed app's state changes, it gets the whole new state within about 50 ms, and changes that arrive together are one event. macOS doesn't report a Desktop that is added or removed without switching, so that shows up with the next change.
- **AI-08.** When an app sends a command, it runs the same action as the shortcut. `switch-desktop` replies once macOS shows another Desktop or Momentum gives up, and always sends macOS's shortcut because no key was pressed. Read the state for the outcome. A `number` known not to exist is refused. `toggle-keep-awake` works without tiling permissions, and is `unavailable` with Keep Awake's own message when macOS refuses.
- **AI-09.** When an app reserves space at an edge, tiles stay out of it and keep the user's padding on every side. The size counts from the display's own edge, so space the menu bar or Dock already takes isn't added twice. When several apps reserve the same edge, the largest size counts. The space is freed when the app sends size 0, disconnects, quits or crashes, and when the display disconnects.
- **AI-10.** When an app stops reading its messages or sends more than 64 KB without a line break, Momentum disconnects it.
- **AI-11.** When an app reads the state, a Desktop counts as occupied while it has a window of an app with a Dock icon. Hidden, minimized and closed windows don't count, and neither does a window that is on every Desktop. Without tiling permissions, `occupiedDesktops` is null. A window that opens, closes or moves on a Desktop that isn't showing can show up only with the next change.
- **AI-12.** When an app sends `previous-desktop` or `next-desktop`, it runs the same action as the shortcut (MD-36) and replies like `switch-desktop`. With no other occupied Desktop, it does nothing and succeeds.
- **AI-13.** When an app sends `send-to-desktop`, it runs the same action as the shortcut, and replies once macOS confirmed the move and, with `follow`, the switch (MD-12, MD-35). It works while tiling is paused.
- **AI-14.** When an app sends `outline`, Momentum outlines the focused window, tiled or floating, just outside its edge and with its corners. The outline moves with the window one display refresh behind it, lets clicks through, and hides in Mission Control, in fullscreen and while tiling is paused. There is one outline: when another app asks, its own replaces it. It goes when the app removes it, disconnects, quits or crashes.
- **AI-15.** When an app sends `move-divider` or `rotate-split`, it runs the same action as the shortcut (MD-38, MD-40). It succeeds even when there is nothing to move or rotate.
- **AI-16.** When an app sends `toggle-scratchpad` or `send-to-scratchpad`, it runs the same action as the shortcut and replies once the windows have moved (MD-43 to MD-46). Windows in the scratchpad don't make a Desktop occupied (AI-11).
- **AI-17.** When an app sends `toggle-flow` or `end-flow`, it runs the same action as the shortcut (FL-13), also without tiling permissions. The first session can make macOS ask about notifications (FL-09). An event follows when a session or break starts, pauses, goes on or ends. The time that passes is no event, because `endsAt` stays the same.
- **AI-18.** When an app sends `toggle-tiling`, it changes the same switch as Automatic tiling in the menu, and `tiling` in the state follows. Without tiling permissions it's `unavailable`.

## Why not XPC

XPC was tried first. A named XPC service has to be registered with launchd, and Momentum is an ordinary app. A listener created by a plain process starts without an error but clients can't reach it (error 4099, macOS 27.2). A bundled launch agent would fix that, at the cost of a second process and a background item in Login Items. A socket needs neither, still identifies each app by its signature, and is usable from any language.
