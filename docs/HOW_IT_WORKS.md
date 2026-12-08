# How CapyBar works

## Hiding

macOS 27 has a private "assessment mode" (`MBAssessmentModeAssertion` in `MenuBarClientCore`): while it is active, the menu bar shows icons only for an allowlist of apps. CapyBar holds that assertion with every running app on the list except the ones you hid.

The assertion lives exactly as long as the CapyBar process, which is why quitting or crashing restores everything. If MenuBarAgent restarts, the Mac wakes, or the session comes back from another user, CapyBar sends it again, retrying while MenuBarAgent is not ready (see [Reliability](RELIABILITY.md)).

MenuBarAgent matches allowlisted apps by bundle ID through LaunchServices, so CapyBar's own icon stays visible only when the running copy is the one LaunchServices resolves. That is why CapyBar hides nothing unless it runs from `/Applications`; a copy opened anywhere else moves itself there and starts again.

## Opening a hidden item

To open a hidden item, CapyBar briefly adds its app back to the allowlist, waits for the icon to appear and presses it through Accessibility (`AXPress`), falling back to a real click if the app doesn't respond. A right click on a hidden icon sends a real right click instead, so the app's own right-click menu opens; an app that ignores it opens its usual menu. When the menu closes, the icon is hidden again.

The panel shows app icons, not captures of the menu bar glyphs, so CapyBar never needs Screen Recording.

When the bar is full, macOS folds some icons behind an overflow arrow, and their apps publish no status item until the icon is drawn. CapyBar finds them through MenuBarAgent's own windows instead: each app with a place in the bar shows up there as an element owned by its process, and CapyBar records only that process ID without opening the element. Such apps stay in the panel and can be hidden like any other. If a hidden app's icon does not fit when you open it, CapyBar briefly hides every other app's icon (Apple's own items and CapyBar stay) so macOS can draw it, and gives them back once its menu closes. Only if it still does not fit does CapyBar report that the menu bar has no room; it never treats such an app as one without an icon.

## Clicking the clock

While the assertion is held, macOS treats the Mac as being in an exam and ignores clicks on the clock, so Notification Center can't open from it. Its own entry points are reserved for Apple's processes, and no setting of the assertion allows notifications, so the only way through is to lift the assertion.

While hiding is on, CapyBar holds a press on the clock back with an event tap (Accessibility allows it; every other click passes untouched). It releases the assertion, waits until MenuBarAgent answers Accessibility again (it does only once the release took effect, and at least 80 ms after it), and then lets the press through, so exactly one click reaches the clock and macOS opens Notification Center itself. Letting the user's own click race the release instead either lost it or, with a replayed click on top, opened and closed the panel at once. A click anywhere else before the press went through drops it, so the panel never opens after you moved on.

The clock counts over the whole height of the menu bar, and its frame is read again whenever its text changes (MenuBarAgent reports this through Accessibility), so a wider date or time never leaves part of it unclickable. A restarted MenuBarAgent draws a new clock about half a second after the old one goes, so CapyBar looks for it a few more times (for up to 16 s) until it finds it.

Hidden icons show while Notification Center is open, as they would without CapyBar. A click left of its panel hides them again at once, so the bar changes while the panel slides out. A click on the clock closes the panel, and a second one soon after reopens it without hiding in between. A click on another icon in the bar keeps the icons until its menu closes. Other ways of closing (Escape, a swipe) are noticed by reading the window list every 50 ms while the panel is open. After 10 minutes CapyBar hides again in any case. A press is never held longer than 1.5 s.

The tap is up only while the pointer is over the menu bar or just below it, or while a press is held. A tap that outlives the Accessibility grant would make macOS refuse every click it passes on, and a running app can't tell reliably that the grant is gone: `AXIsProcessTrusted()` answers from a cache that a quick flip of the switch or `tccutil reset` can leave on the old answer. Scoped like this, moving the pointer away from the bar takes the tap down whatever that answer says, and macOS checks the real grant each time a new tap is made. CapyBar follows the pointer with a second, listen-only tap on its own thread. It can't hold or change a click, Accessibility covers it, and it costs less than half of what AppKit's global mouse monitor did, because a move never wakes the main thread. Without the grant macOS refuses it, and the clicks tap never goes up either. While Notification Center is open, a click left of its panel is learnt from the same tap. A tap macOS turns off is never turned back on, only replaced by a new one.

## Camera and microphone

Up to macOS 27.2 any assertion also hides macOS's camera and microphone pill (`com.apple.menuextra.audiovideo`, drawn by MenuBarAgent), and no setting of the assertion keeps it. 27.3 is reported to keep it (as `av-module-pill-…`). CapyBar learns that the microphone is in use from Core Audio's processes: any process but CapyBar that records from a device hearing a microphone. A process tap (capturing what the Mac plays, which macOS shows in purple) doesn't count, nor does input from devices Core Audio doesn't name, since that may be a tap too. A camera is in use when CoreMediaIO says it runs somewhere; virtual cameras (OBS, Camo) are skipped, since they can say so all the time, and the real camera behind one still counts. CapyBar listens to every audio device's "running somewhere" flag, each process's recording flag, the default input and the device lists, and to each camera: no single one is reliable (on 27.2.1 Chrome's process never announced its input, and a Bluetooth microphone may never say it runs), so any of them reads everything again. Everything is read once more 0.5 s after a change, since a value can flip after its announcement, and a dot goes only after 1 s off, so an app restarting its input doesn't make it blink. Listeners use the C API: removing a block listener reports success but leaves it firing. They are added again after Core Audio restarts, the Mac wakes or the user comes back, so nothing polls and no camera or microphone permission is needed. While one is in use, the capybara shows an orange dot for the microphone or a green one for the camera (a coloured view over the ring in the template image, so the capybara is still tinted like every other icon), and the panel shows a row for it.

Clicking the row closes the panel, releases the assertion, waits for the pill to appear in MenuBarAgent's extras bar (about 0.15 s), presses it through Accessibility and waits for its menu (about 0.1 s): a new Control Center or MenuBarAgent window hanging right under the pill, so an icon the lift brings back late isn't taken for it. Hidden icons stay shown while the menu is open, and the assertion comes back once its window is gone (watched every 0.1 s, for 10 minutes at most). The menu would stay open if the assertion came back at once (measured on 27.2), but icons vanishing while you look at the menu reads as a bug. If the pill doesn't appear within a second, or nothing opens after two presses, CapyBar hides again and says so in the panel. Where the pill is still drawn under the assertion (reported for macOS 27.3, where it becomes `av-module-pill-…`), it is pressed without a lift.

Apple's public `AVCaptureDevice.showSystemUserInterface(_:)` opens nothing for an app that isn't capturing itself, and the private assertion that hides this menu needs an Apple entitlement, so the lift is the only way.

## Shortcut and search

The shortcut you record is registered with Carbon's `RegisterEventHotKey`, which delivers only that one combination: no Input Monitoring or Accessibility permission, and no other keystroke is ever seen. While the panel is open, CapyBar reads only its own key presses.

Search matches the names in the panel, ignoring case and accents: prefix first, then word starts, then initials ("im" for iStat Menus), then anywhere. When the selected name starts with what you typed, the rest of it shows in grey after the caret, so you see what Return opens. Tab fills it in; with nothing left to fill, Tab moves on to the next part of the panel.

Typing goes through macOS's text input, as in any text field, so it works in every language: input methods compose (Japanese, Chinese, Korean), dead keys put accents on letters, and ⌥ letters type. The arrows, Return, Tab and Escape stay with the panel, except while an input method is composing: then they choose among its candidates.

## Private API safety

`MenuBarClientCore` is loaded at runtime, and the classes and method signatures CapyBar needs are checked once, before the first call. If anything is missing or has changed, the feature turns itself off instead of calling into it, and the icons stay visible.
