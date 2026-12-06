# Reliability

Hidden icons must stay hidden through the things a Mac does every day. CapyBar's restriction lives in MenuBarAgent, not in CapyBar, so anything that resets MenuBarAgent's state drops it. When that happens the icons come back (CapyBar always fails open), and CapyBar sends the restriction again.

## What CapyBar does

| Event | What drops the restriction | What CapyBar does |
|---|---|---|
| MenuBarAgent restarts (crash, `killall`, some system updates) | The restriction dies with the old process | Notices the new MenuBarAgent and resends after 1 s. The clock's new frame is looked for until found, so clicking it keeps opening Notification Center |
| The Mac wakes from sleep | MenuBarAgent may restart or forget it | Resends 2 s after wake. Listens to microphones and cameras again, in case a change went by while devices came back |
| Switching back from another user, unlocking | Same | Resends 1 s after the session is active |
| Restart and login | CapyBar can start before MenuBarAgent accepts requests | A refused or unanswered request is retried |
| A hidden app updates and relaunches | Nothing: apps are hidden by bundle ID | Hidden again the moment it launches; the allowlist doesn't change, so the bar isn't re-laid out |
| Accessibility taken away while CapyBar runs | Nothing, but the clock's click tap must not outlive the grant: macOS would refuse every click it passes on | The tap is up only while the pointer is over the menu bar, so moving away takes it down; every new tap is checked by macOS against the real grant |
| Any request refused or unanswered (3 s) | Every icon is shown (fail-open) | Retries |
| A click on the clock | CapyBar itself, while Notification Center is open, so macOS takes the click | Sends it again when Notification Center (and any menu opened from the bar meanwhile) closes, or if nothing opened; after 10 minutes at most. Other resends wait for it |
| A click on the camera and microphone row | CapyBar itself, while macOS's camera and microphone menu is open, so MenuBarAgent draws the pill it opens from | Sends it again when the menu closes, or at once if the pill or the menu doesn't show up; after 10 minutes at most. Other resends wait for it |

A resend is tried up to 4 times, waiting twice as long before each retry (about 15 s in all after a restart, 30 s after a failure). Several events at once (waking usually restarts MenuBarAgent too) make one resend. Nothing is resent while nothing hidden is running or while all icons are shown. If every retry fails, CapyBar gives up and the icons stay visible, which is the safe outcome; the next event tries again.

The logic is `RestrictionKeeper` in `Sources/CapyBarCore`; the events are wired up in `CubbyController`.

## How it's checked

**Automated** (`swift run CapyBarTests`, runs in CI): `ReliabilityTests` covers every row of the table above with the system faked, including retries, refusals and timeouts that fail open, and a stale reply arriving after a newer event. Most of it runs on a test clock with the shipping delays, so it checks exact timing without waiting; one section keeps the real timers.

**On a real Mac** (`scripts/check-reliability.sh`), with CapyBar in /Applications and a running app hidden:

```bash
scripts/check-reliability.sh agent                       # restarts MenuBarAgent, expects the restriction restored
scripts/check-reliability.sh relaunch com.example.App    # quits and reopens a hidden app, expects no failures (exit 2: nothing in the log either way)
scripts/check-reliability.sh report 30                   # after sleep, a restart or a user switch: what happened
```

The script reads only the `[event=…]` markers in CapyBar's log lines (`LogEvent` in `Sources/CapyBarCore/Log.swift`), and a test checks that every marker it looks for is one the app writes, so rewording a log line can't break it.

Sleep and restart can't be scripted safely, so check them by hand:

1. Hide an app that's running. Sleep the Mac (Apple menu → Sleep), wait a minute, wake it. The icon stays hidden (it may flash for a moment). `scripts/check-reliability.sh report 5` shows `keeper.restored trigger=woke`.
2. Restart with Open at Login on. After login the icons of hidden apps don't show up. `report 5` shows no `keeper.gave-up`.
3. Update a hidden app (or quit and reopen it). Its icon stays hidden and still opens from the panel.
4. Switch to another user and back. `report 5` shows `keeper.restored trigger=sessionActivated`.

For the full log, see the `log show` command in [AGENTS.md](../AGENTS.md#gotchas).
