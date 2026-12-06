# Security

## What CapyBar can access

- **Accessibility.** Needed to read menu bar items (`AXExtrasMenuBar`) and press them (`AXPress`). To list icons macOS folded behind the menu bar's overflow arrow, it also reads which processes own a place in MenuBarAgent's bar; it never opens those apps' elements or menus. CapyBar does not read window contents, keystrokes or text in other apps.
- **Clicks, while icons are hidden.** To open Notification Center from the clock, CapyBar watches left clicks with an event tap, which Accessibility allows. Only a click on the clock is held, for at most 1.5 s; every other click passes at once. The tap is up only while the pointer is over the menu bar; to know when, a second, listen-only tap follows the pointer. It only sees where the pointer is and never holds anything. Nothing is recorded or stored. [Details](docs/HOW_IT_WORKS.md#clicking-the-clock).
- **No Screen Recording.** The panel shows app icons, not captures of the menu bar.
- **No network by default.** No analytics or accounts. The only request CapyBar ever makes is the update check: when you choose Check for Updates or turn on automatic checks, it downloads `version.json` from the latest GitHub release over HTTPS, without cookies.
- **Microphone and camera use, read locally.** To show the dot on the capybara and the row in the panel, CapyBar asks Core Audio and Core Media IO whether any app is using a microphone or camera. It never opens one itself, so it needs no permission for them and can't hear or see anything. Nothing from it is stored or sent.
- **Network state, read locally.** To show VPN status, CapyBar reads which VPNs are set up and whether one is connected from macOS's System Configuration. Nothing from it is stored or sent.
- **Stored data.** Only the apps it has seen, which of them are hidden, their order and a few settings, in `UserDefaults` (`app.capybar.CapyBar`). *Open at login* is a standard login item.

Releases are built by GitHub Actions from the tagged commit, with a build provenance attestation. To check a download: `gh attestation verify CapyBar.zip -R stepn1k/CapyBar`. From 0.6 the app is signed with a Developer ID (team `JWZV3K7K8X`) and notarized by Apple: `spctl --assess --verbose=2 /Applications/CapyBar.app`. The signing keys are GitHub secrets that only the release job on `main` can read.

CapyBar calls a private macOS framework (`MenuBarClientCore`), checked before first use and turned off if Apple changed it. See [How it works](docs/HOW_IT_WORKS.md#private-api-safety).

## Reporting a vulnerability

Please do not open a public issue. Use **[Report a vulnerability](../../security/advisories/new)** on the Security tab of this repository. I will reply as soon as I can.
