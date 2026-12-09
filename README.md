<p align="center">
  <img src="docs/icon.png" width="96" alt="CapyBar icon">
</p>

<h1 align="center">CapyBar</h1>

<p align="center">
  Hide the menu bar icons you don't need.<br>
  Easy, free and open source. Made for <b>macOS 27</b>.
</p>

<p align="center">
  <a href="https://github.com/stepn1k/CapyBar/releases/latest/download/CapyBar.zip">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/download-dark.svg">
      <img src="docs/download-light.svg" height="56" alt="Download CapyBar for macOS">
    </picture>
  </a>
  <br>
  <sub>0.5 MB. Smaller than the GIF below.</sub>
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
  <a href="#faq">FAQ</a> ·
  <a href="#whats-next">What's next</a>
</p>

<p align="center">
  <img src="docs/demo.gif" width="480" alt="Switching on apps in CapyBar's settings removes their icons from the menu bar. Clicking the capybara shows them in a panel.">
</p>

CapyBar removes the icons of the apps you choose from the menu bar. Click the capybara to see them and use them like before. With fewer icons, the ones hidden behind the notch fit again.

## Features

- **Hide the icons you pick.** Switch an app on and its icon leaves the menu bar. Switch it off to bring the icon back.
- **Open them from the panel.** Click the capybara, then an icon, and its menu opens.
- **Find an icon from the keyboard.** Set a shortcut, type a few letters, press <kbd>Return</kbd>.
- **See your VPN.** The capybara wears a small shield while a VPN is on.
- **Know when the mic or camera is on.** An orange or green dot shows on the capybara.
- **The clock still works.** Click it and Notification Center opens.
- **In your language.** English and Russian (Русский), following the language of macOS.

<table>
  <tr>
    <td width="55%" align="center"><br><img src="docs/keyboard.gif" width="100%" alt="The shortcut opens the panel with the search field ready. Typing “sl” shows the rest of “Slack” in grey, Tab fills it in, and Slack is the only icon left."><br><br></td>
    <td width="45%" valign="middle">
      <h3>Search from the keyboard</h3>
      <p>Set a shortcut, type a name, <kbd>Tab</kbd> fills in the rest, <kbd>Return</kbd> opens its menu.</p>
    </td>
  </tr>
  <tr>
    <td width="55%" align="center"><br><img src="docs/vpn.png" width="100%" alt="The capybara wears a shield. The panel shows the connected VPN under the hidden icons."><br><br></td>
    <td width="45%" valign="middle">
      <h3>VPN status</h3>
      <p>The capybara wears a shield while a VPN is on. The VPN stays in the panel, even with its own icon hidden.</p>
    </td>
  </tr>
  <tr>
    <td width="55%" align="center"><br><img src="docs/camera.png" width="100%" alt="A green dot sits on the capybara. The panel shows a Camera and Microphone row, In Use, under the hidden icons."><br><br></td>
    <td width="45%" valign="middle">
      <h3>Mic and camera in use</h3>
      <p>An orange dot for the microphone, a green one for the camera. Click the row for video effects and Mic Mode.</p>
    </td>
  </tr>
  <tr>
    <td width="55%" align="center"><br><img src="docs/keyboard-settings.gif" width="100%" alt="The arrow keys reach the gear and open the settings. Space hides Tot, Option-Up moves it up the list, Tab goes to the options and Space turns VPN status off and on."><br><br></td>
    <td width="45%" valign="middle">
      <h3>Set it up without the mouse</h3>
      <p>The arrow keys go down into the settings, <kbd>Space</kbd> switches a row, <kbd>Tab</kbd> jumps to the next part. <kbd>⌥</kbd><kbd>↑</kbd> <kbd>⌥</kbd><kbd>↓</kbd> reorder apps.</p>
    </td>
  </tr>
</table>

## Good to know

- **Light.** Native Swift with no third-party code. Uses no CPU while idle.
- **One permission.** Accessibility only. No Screen Recording, no Input Monitoring.
- **Private.** No analytics, no accounts. Goes online only to check for updates, if you allow it.
- **Safe to quit.** Quit CapyBar and every icon comes back. Hidden icons stay hidden after sleep, restarts and app updates.

## Install

1. [Download CapyBar](https://github.com/stepn1k/CapyBar/releases/latest/download/CapyBar.zip) and open it. It needs macOS 27.
2. Allow Accessibility when asked.
3. Pick the apps to hide.

Or install it with [Homebrew](https://brew.sh):

```bash
brew tap stepn1k/capybar https://github.com/stepn1k/CapyBar
brew install --cask stepn1k/capybar/capybar
```

`brew upgrade --cask capybar` updates it.

If CapyBar is useful to you, give it a ⭐ on GitHub. It helps others find it.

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

Right-click the capybara and choose **Uninstall CapyBar**. It removes its settings and permission, then moves itself to the Trash.

Installed with Homebrew:

```bash
brew uninstall --cask --zap capybar
```

Deleted the app by hand? Remove its settings too:

```bash
defaults delete app.capybar.CapyBar
```
</details>

## What's next

You decide. Vote ⬆️ for the [ideas](https://github.com/stepn1k/CapyBar/discussions/categories/ideas?discussions_q=category%3AIdeas+sort%3Atop) you want, or post your own. The ideas with the most votes get built first.

## More

[How it works](docs/HOW_IT_WORKS.md) · [Reliability](docs/RELIABILITY.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Questions](https://github.com/stepn1k/CapyBar/discussions) · [Report a bug](https://github.com/stepn1k/CapyBar/issues/new/choose)

CapyBar is [MIT](LICENSE) licensed and free. If you'd like to say thanks, there's [Ko-fi](https://ko-fi.com/Q1Z22BJXA9) ☕
