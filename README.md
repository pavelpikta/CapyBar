<p align="center">
  <img src="docs/icon.png" width="96" alt="CapyBar icon">
</p>

<h1 align="center">CapyBar</h1>

<p align="center">
  Lightweight menu bar manager for <b>macOS 27</b>.<br>
  Free and open source.
</p>

<p align="center">
  <a href="https://github.com/stepn1k/CapyBar/releases/latest/download/CapyBar.zip">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/download-dark.svg">
      <img src="docs/download-light.svg" height="56" alt="Download CapyBar for macOS">
    </picture>
  </a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white" alt="Native Swift app">
  <img src="https://img.shields.io/badge/dependencies-none-brightgreen" alt="No dependencies">
  <a href="SECURITY.md"><img src="https://img.shields.io/badge/notarized-by%20Apple-8250DF?logo=apple" alt="Signed and notarized by Apple"></a>
  <a href="https://github.com/stepn1k/CapyBar/releases/latest"><img src="https://img.shields.io/github/v/release/stepn1k/CapyBar?label=release&color=blue" alt="Latest release"></a>
</p>

<p align="center">
  <a href="#features">Features</a> ·
  <a href="#install">Install</a> ·
  <a href="#faq">FAQ</a>
</p>

Too many menu bar icons, or some stuck behind the notch? CapyBar hides the ones you pick and keeps them one click away, under the capybara.

- **Light and native.** Built in Swift with no third-party code. Uses no CPU while idle.
- **Private.** No analytics, no accounts. Goes online only to check for updates, if you allow it.
- **One permission.** Accessibility only. No Screen Recording, no Input Monitoring.
- **Nothing gets stuck.** Quit CapyBar and every icon is back.
- **Stays put.** Icons stay hidden after sleep, restarts and app updates.
- **The clock still works.** Click it and Notification Center opens, as always.

## Features

<table>
  <tr>
    <td width="50%" valign="top" align="center">
      <p></p>
      <p><img src="docs/demo.gif" width="380" alt="Switching on apps in CapyBar's settings removes their icons from the menu bar. Clicking the capybara shows them in a panel."></p>
      <h3>Hide the icons you pick</h3>
      <p>Switch on an app and its icon leaves the menu bar. It waits in the panel under the capybara.</p>
      <p></p>
    </td>
    <td width="50%" valign="top" align="center">
      <p></p>
      <p><img src="docs/keyboard-settings.gif" width="380" alt="Tab moves from the icons to the settings. The arrow keys pick a row on the Options tab and Space turns VPN status off. On the Apps tab Space hides and shows apps. Typing “cl” finds Claude."></p>
      <h3>Change settings without the mouse</h3>
      <p>The arrow keys go from the icons down into the settings. Turn a row on or off with <kbd>Space</kbd>. <kbd>⌥</kbd><kbd>↑</kbd> and <kbd>⌥</kbd><kbd>↓</kbd> change the order of apps.</p>
      <p></p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top" align="center">
      <p></p>
      <p><img src="docs/keyboard.gif" width="380" alt="The shortcut opens the panel with the search field ready. The arrow keys move between hidden icons. Typing “slack” narrows the panel down to Slack."></p>
      <h3>Find any icon from the keyboard</h3>
      <p>Set a shortcut in settings and CapyBar opens ready to search. Type a name (the rest of it shows in grey, <kbd>Tab</kbd> fills it in) or use the arrow keys, then press <kbd>Return</kbd>.</p>
      <p></p>
    </td>
    <td width="50%" valign="top" align="center">
      <p></p>
      <p><img src="docs/vpn.png" width="380" alt="The capybara wears a shield. The panel shows the connected VPN under the hidden icons."></p>
      <h3>See your VPN at a glance</h3>
      <p>When a VPN is on, the capybara wears a small shield. The VPN sits under the hidden icons in the panel, even if its own icon is hidden.</p>
      <p></p>
    </td>
  </tr>
  <tr>
    <td colspan="2" valign="top" align="center">
      <p></p>
      <p><img src="docs/camera.png" width="380" alt="A green dot sits on the capybara. The panel shows a Camera and Microphone row, In Use, under the hidden icons."></p>
      <h3>Know when the mic or camera is on</h3>
      <p>The capybara shows an orange dot while an app uses the microphone, a green one for the camera. Click the row in the panel to open macOS's menu for video effects and Mic Mode.</p>
      <p></p>
    </td>
  </tr>
</table>

## Install

1. [Download CapyBar](https://github.com/stepn1k/CapyBar/releases/latest/download/CapyBar.zip) and open it.
2. Allow Accessibility when asked.
3. Pick the apps to hide.

Or install it with [Homebrew](https://brew.sh):

```bash
brew tap stepn1k/capybar https://github.com/stepn1k/CapyBar
brew install --cask stepn1k/capybar/capybar
```

`brew upgrade --cask capybar` updates it.

Like CapyBar? A ⭐ on GitHub helps others find it.

## FAQ

<details>
<summary><b>My menu bar icons are hidden behind the notch. How do I get to them?</b></summary>

Hide the icons you don't need every day, and the rest fit next to the notch again.
</details>

<details>
<summary><b>Is CapyBar an alternative to Bartender, Ice or Hidden Bar?</b></summary>

Yes, for the main job: choosing which icons are shown. CapyBar is free, native and lightweight. It hides whole apps rather than single icons.
</details>

<details>
<summary><b>Does clicking the clock still open Notification Center?</b></summary>

Yes, but your hidden icons show while it is open. macOS 27 blocks Notification Center while icons are hidden, so CapyBar brings them back until you close it. A two-finger swipe from the right edge of the trackpad opens it without showing them.
</details>

<details>
<summary><b>Why did Focus or Now Playing disappear from the menu bar?</b></summary>

While any app is hidden, macOS also hides some of its own icons, like Focus and Now Playing.
</details>

<details>
<summary><b>Can a macOS update break CapyBar?</b></summary>

It can, because CapyBar uses a private part of macOS. If that changes, CapyBar stops hiding and every icon stays visible until CapyBar is updated.
</details>

<details>
<summary><b>How do I uninstall it?</b></summary>

Right-click the capybara and choose Uninstall CapyBar. It removes its settings and permission, then moves itself to the Trash. If you deleted it by hand, also run `defaults delete app.capybar.CapyBar`. Installed with Homebrew? Run `brew uninstall --cask --zap capybar`.
</details>

## More

[How it works](docs/HOW_IT_WORKS.md) · [Reliability](docs/RELIABILITY.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Questions](https://github.com/stepn1k/CapyBar/discussions) · [Report a bug](https://github.com/stepn1k/CapyBar/issues/new/choose)

CapyBar is [MIT](LICENSE) licensed.
