# AGENTS.md

A short guide for anyone changing CapyBar's code, people and AI agents alike. Users want the [README](README.md) instead.

CapyBar is a macOS 27 menu bar app that hides other apps' menu bar icons. It holds a private MenuBarAgent "assessment mode" allowlist ([how it works](docs/HOW_IT_WORKS.md)). Hidden icons wait in a panel under the capybara icon. It's Swift 6 and SwiftPM, with no Xcode project and no dependencies.

## Commands

```bash
swift build                                                                  # build
swift run CapyBarTests                                                       # tests; exit 0 = all passed
swift run CapyBarTests clock                                                 # only suites whose names contain "clock"
swift format lint --strict --recursive Sources Package.swift scripts/make-icon.swift   # lint, CI fails on any finding
scripts/bundle.sh --install                                                  # build CapyBar.app into /Applications
scripts/bundle.sh                                                            # build into ./build only (--zip also packs build/CapyBar.zip)
```

## Where to change what

| To change… | Look in (`Sources/…`) |
|---|---|
| Which apps may show icons | `CapyBarCore/Allowlist.swift` |
| The call into MenuBarAgent (private API) | `MenuBarPrivate/`, `CapyBarCore/Restriction.swift` |
| Re-hiding after sleep, restarts, user switch | `CapyBarCore/RestrictionKeeper.swift`, `MenuBarAgentWatch.swift`; events wired in `CapyBar/CubbyController.swift` |
| Finding other apps' icons (Accessibility) | `CapyBarCore/MenuBarScanner.swift` |
| Opening a hidden icon's menu | `CapyBarCore/ItemPresser.swift` |
| Panel keys and search | `CapyBarCore/PanelNavigator.swift`, `PanelSearch.swift`; key monitor in `CapyBar/StatusItemController.swift` |
| VPN status (shield on the capybara, VPN row in the panel) | `CapyBarCore/NetworkWatch.swift`, `VPNStatus.swift`; wired in `CapyBar/CubbyController.swift` (VPN section), drawn in `StatusItemController.swift`, `CapybaraIcon.swift`, `PanelView.swift` |
| Microphone and camera (dot on the capybara, row in the panel that opens macOS's menu for them) | `CapyBarCore/CaptureWatch.swift`, `CaptureControls.swift`; wired in `CapyBar/CubbyController.swift` (Microphone and camera section), drawn in `CapybaraIcon.swift`, `PanelView.swift` |
| Clicking the clock while icons are hidden (opens Notification Center) | `CapyBarCore/ClockBridge.swift` (`ClockGate` decides which clicks the tap holds, `ClockEngine` runs a session), lift and resume in `Restriction.swift`; wired in `CapyBar/CubbyController.swift` (Clock section) |
| Global shortcut | `CapyBar/HotkeyCenter.swift`, `CapyBarCore/KeyCombo.swift` |
| Languages (English in code, Russian in `Resources/ru.lproj/Localizable.strings`, copied in by `bundle.sh`) | Every user-visible string is its own key: write `String(localized: "…")` for a `String`, a plain literal for SwiftUI `Text`/`Button`/`.help`; then add the translation (keep every `%@`/`%d`). `CapyBarTests/LocalizationTests.swift` checks the file |
| Stored settings | `CapyBarCore/Preferences.swift` |
| App state, glue between all of the above | `CapyBar/CubbyController.swift` |
| Menu bar icon, right-click menu, opening and closing the panel | `CapyBar/StatusItemController.swift`, `CapybaraIcon.swift`, `CapyBarCore/OutsideClickWatcher.swift` |
| Panel and settings UI | `CapyBar/PanelView.swift`, `SettingsView.swift` (the "?" tips are here too) |
| Install location, moving into /Applications | `CapyBarCore/InstallLocation.swift`, `CapyBar/AppMover.swift` |
| Updates, login item, uninstall | `CapyBarCore/UpdateCheck.swift`, `CapyBar/Updater.swift`, `LoginItem.swift`, `Uninstaller.swift` |
| Tests | `CapyBarTests/<Area>Tests.swift`. List new test functions in `suites` in `CapyBarTests/main.swift` (the full run fails if one is missing); throwaway settings via `withTestDefaults`, time via `ManualClock` |
| Build, CI, releases | `scripts/bundle.sh`, `scripts/next-version.sh`, `.github/workflows/` (the steps are explained in comments in `release.yml`) |
| App icon | `scripts/make-icon.swift` (compresses with `pngquant` if installed) |
| Website (stepn1k.github.io/CapyBar) | `site/index.html` (one static page, no build step, no trackers; `site/media` links to `docs/`), deployed by `.github/workflows/pages.yml` |

`CapyBarCore` contains no UI. Put logic there so it can be tested with fakes. `CapyBar` holds the AppKit/SwiftUI app.

## Rules that must stay true

- **Fail open.** If CapyBar quits, crashes or hits an error, every icon shows again. Never add a state that can leave icons hidden without CapyBar running.
- **Private API is checked first.** `MenuBarClientCore` is loaded at runtime and validated before the first call. If it is missing or changed, the feature turns off.
- **One permission.** Accessibility only. No Screen Recording, no Input Monitoring. The global shortcut uses Carbon `RegisterEventHotKey`, which sees only its own combination. The clock's taps, the active one that holds clicks and the listen-only one that follows the pointer, are both covered by Accessibility.
- **No network** except the opt-in update check (`version.json` from the latest GitHub release). No analytics, no accounts.
- **Event-driven.** No repeating timers. React to app launches, wake, MenuBarAgent restarts and user actions. The one exception is short polling while something the user opened is on screen (an icon's menu, Notification Center from the clock), which stops by itself.
- **Runs only from `/Applications`.** MenuBarAgent resolves bundle IDs through LaunchServices.
- **Tests never touch the real menu bar.** The private API, Accessibility and clicks are faked.
- **No default global shortcut.** It would take a combination away from every app.
- **MIT.** Never copy code from GPL projects (for example Ice). MIT or Apache-2.0 code is fine with attribution.

## Done checklist

1. Lint, tests and build pass (commands above).
2. Update the docs that your change makes untrue:
   - behaviour users see: README "Features", "Install" and "FAQ", and the "?" tips in `SettingsView.swift`
   - the website, `site/index.html`: it repeats the README's promises, features, install steps and FAQ, and its hero shows a copy of the panel. Check it whenever an app change or a README edit makes something there untrue (a feature added or removed, a limit, the permission, the download size, the macOS version, an install step, how the panel looks). Most changes don't touch it; only fix what is no longer true, in the same commit.
   - how hiding works: `docs/HOW_IT_WORKS.md`
   - re-hiding after events: `docs/RELIABILITY.md`, plus `scripts/check-reliability.sh agent` on a real Mac
   - permissions, network or stored data: `SECURITY.md`
3. Write commit subjects for users ("Search hidden icons", not "Add PanelSearch"), one change per commit: they become the release notes ([releases](CONTRIBUTING.md#releases)).
4. Maintainer only (outside pull requests leave the version alone): for a new feature, raise `CFBundleShortVersionString` in `Resources/Info.plist` to the next minor; otherwise the push to `main` releases the next patch.

## Gotchas

- Tests are a plain executable using `check()` and `section()` from `TestKit.swift`, because the Command Line Tools ship without XCTest.
- Without the maintainer's signing certificate, builds are ad-hoc signed, so every rebuild needs Accessibility granted again. `bundle.sh --install` removes the stale entry.
- Panel keys go through an AppKit key monitor, not SwiftUI focus, because a popover doesn't reliably give SwiftUI focus. `PanelKeyRoute` and `PanelNavigator` hold the logic; the views only draw the state.
- Log lines carrying an `[event=…]` marker (`LogEvent`) are read by `scripts/check-reliability.sh`: keep the marker when rewording them.
- Logs: `log show --info --last 30m --predicate 'subsystem == "app.capybar.CapyBar" AND process == "CapyBar"'`. Settings live in `defaults read app.capybar.CapyBar`.
- Hold Option while launching to start with every icon visible.
- Released builds have no symbol names. Each release carries `CapyBar-dSYM.zip` with the symbols of that exact build: unzip it and read a crash report's addresses with `atos -o CapyBar.app.dSYM -arch arm64 -l <load address> <address>`, or keep it next to the report and Console symbolicates it.
- Local testing: `CAPYBAR_SIGN_IDENTITY=-` forces an ad-hoc signature; `CAPYBAR_VERSION=0.0.1` builds an old version, so the update check offers the latest release.
