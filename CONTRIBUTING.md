# Contributing

Thanks for helping with CapyBar.

- **Found a bug?** [Report it](https://github.com/stepn1k/CapyBar/issues/new/choose) with steps to reproduce and your macOS version.
- **A question or an idea?** Ask in [Discussions](https://github.com/stepn1k/CapyBar/discussions). For a bigger change, start there before writing code, so we agree on the approach first.
- **A security problem?** Report it privately, as [SECURITY.md](SECURITY.md#reporting-a-vulnerability) describes, not in a public issue.

## Build and run

You need macOS 27 and the Command Line Tools with Swift 6.

Fork the repository on GitHub, then:

```bash
git clone https://github.com/<you>/CapyBar.git
cd CapyBar
scripts/bundle.sh --install
open /Applications/CapyBar.app
```

`--install` quits CapyBar and replaces the copy in /Applications, also one you installed from a release. CapyBar hides icons only when it runs from there. Your build is ad-hoc signed, so macOS treats it as a new app: the script resets CapyBar's permissions, and you grant Accessibility again after each build. If the reset fails, remove the old CapyBar entry in System Settings › Privacy & Security › Accessibility by hand. To go back to the release, install it again from [Releases](https://github.com/stepn1k/CapyBar/releases/latest).

Hold Option while launching CapyBar to start with every icon visible.

## Changing the code

Read [AGENTS.md](AGENTS.md) first: where things live, the rules and the done checklist. [How it works](docs/HOW_IT_WORKS.md) explains the approach. A pull request can't be merged if it breaks one of these rules:

- If CapyBar quits or fails, every icon shows again.
- Accessibility is the only permission.
- No network except the opt-in update check. No analytics.
- No code from GPL projects (for example Ice). Your contribution is under the [MIT license](LICENSE).

Before opening a pull request, run:

```bash
swift format lint --strict --recursive Sources Package.swift scripts/make-icon.swift
swift run CapyBarTests
swift build
```

CI runs the same checks and fails on any lint finding.

## Pull requests

Push a branch to your fork and open a pull request against `main`. In the description, say:

- what changes for people who use CapyBar, and the issue or discussion it comes from;
- how you tested it on your Mac;
- for changes to the UI, a screenshot or a short GIF;
- for changes to hiding, the result of `scripts/check-reliability.sh agent` (see [Reliability](docs/RELIABILITY.md)), or that you didn't run it.

Leave the version in `Resources/Info.plist` and `Casks/capybar.rb` as they are: the maintainer and the release workflow set them.

## Releases

Every merge to `main` that changes the app is released automatically. The release notes list the subjects of its commits, so write them for people who use CapyBar: say what changed for them ("Open CapyBar with a keyboard shortcut", "Keep icons hidden after sleep"), not how ("Add HotkeyCenter"). One change per commit, so each gets its own line.
