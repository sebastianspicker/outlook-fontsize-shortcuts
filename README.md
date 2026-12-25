# <picture><source media="(prefers-color-scheme: dark)" srcset="assets/wordmark-dark.svg"><img src="assets/wordmark-light.svg" alt="Text Size for Outlook" height="96"></picture>

Keyboard shortcuts for changing text display size in Outlook for Mac, with support for both New and Legacy Outlook via Hammerspoon.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/overlay-dark.png"><img src="assets/overlay-light.png" alt="Illustration of the overlay after a change: Larger, Text display size" width="480"></picture>

_Illustration of the overlay that confirms a change. Outlook's settings window opens and closes briefly while the size changes._

> **Archived proof of concept.** This repository is no longer maintained and is provided "as is", without warranty or support. It shows that a missing Outlook for Mac feature (keyboard shortcuts for text size) can be added with open-source software (Hammerspoon) instead of buying a utility. **Alternatives:** [Outlook for Mac text size](https://support.microsoft.com/en-us/outlook/change-font-sizes-in-outlook-for-mac), [macOS Zoom](https://support.apple.com/guide/mac-help/zoom-in-on-your-mac-screen-mchl779716b8/mac). See [Alternatives](#alternatives).

> _Claude was used to polish and proof-read the code and documentation of this repository._

Outlook's interface, localization and macOS permissions can change. Review the configuration and test shortcuts and settings on your own system before reuse; responsibility for any adaptation and use lies with you.

| Shortcut | Action |
|----------|--------|
| `Ctrl+Alt+Cmd+G` | Increase text size |
| `Ctrl+Alt+Cmd+K` | Decrease text size |
| `Ctrl+Alt+Cmd+T` | Toggle between increase and decrease |

Use it to avoid digging through Outlook settings every time you want larger or smaller interface text. Outlook's own `Cmd +` and `Cmd -` only change the text of a message.

## How it works

Everything runs inside the Hammerspoon process; there is no server or daemon. A shortcut opens Outlook's own settings window, moves its text-size control one step through the macOS Accessibility API, and closes the window again.

Which parts are involved, and how do they reach Outlook?

```mermaid
flowchart LR
    user((User))
    subgraph hs [Hammerspoon process]
        init["init.lua"]
        api["outlook-font.lua"]
        cfg["config.lua"]
        olk["outlook.lua"]
        axm["ax.lua"]
        fb["feedback.lua"]
    end
    json[("outlook-font.json")]
    subgraph app [Outlook for Mac]
        settings["Settings window"]
    end
    user -->|hotkey| api
    user -->|menubar click| init
    init -->|"adjustTextSize()"| api
    api -->|"load()"| cfg
    cfg -->|read at startup| json
    api -->|"attempt()"| olk
    olk -->|"menu item or ⌘,"| settings
    olk -->|find elements| axm
    axm -->|read AX tree| settings
    olk -->|"AXPress / set AXValue"| settings
    api -.->|overlay, notification| fb
```

`init.lua` is the user's Hammerspoon config: it loads the module, binds the hotkeys through `bindHotkeys()` and builds the menubar item. `outlook-font.lua` owns the policy: one change at a time (busy guard), activating Outlook, retries and the toggle direction. `outlook.lua` does one attempt against Outlook's UI, using the window snapshots of `ax.lua`; it handles New and Legacy Outlook by what the settings window contains. Nothing is stored between runs except what is in `outlook-font.json`; the toggle direction and the settings pane that worked last live in memory until Hammerspoon reloads.

The step-by-step flow of a single shortcut, including retries and size limits, is in [docs/modes.md](docs/modes.md).

### Code map

| Path | Responsibility |
|------|----------------|
| [`init.lua`](init.lua) | Example `~/.hammerspoon/init.lua`: loads config, binds hotkeys, menubar item and menu |
| [`outlook-font.lua`](outlook-font.lua) | Public API (`adjustTextSize`, `toggleTextSize`, `bindHotkeys`, `loadConfig`, `menubarIcon`), busy guard, retries, toggle state, what the user is told |
| [`outlook_font/outlook.lua`](outlook_font/outlook.lua) | One attempt: find Outlook, open settings and the right pane, press button or move slider, close window |
| [`outlook_font/ax.lua`](outlook_font/ax.lua) | Reads a window once and finds labels, panes and the size control in it |
| [`outlook_font/config.lua`](outlook_font/config.lua) | Built-in defaults, JSON-with-comments parsing, validation of `outlook-font.json` |
| [`outlook_font/feedback.lua`](outlook_font/feedback.lua) | The on-screen overlay, notifications and the menubar icon |
| [`test/attempt_test.lua`](test/attempt_test.lua) | Plain-Lua tests for all of the above |
| [`test/fake_hammerspoon.lua`](test/fake_hammerspoon.lua) | Fake Hammerspoon and Outlook used by the tests |

## Supported Outlook versions

New Outlook and Legacy Outlook are both supported and detected automatically. Microsoft ended support for Legacy Outlook with Exchange Online in October 2026; with on-premises Exchange it gets security updates until October 9, 2029 ([Microsoft](https://support.microsoft.com/en-us/outlook/end-of-support-for-legacy-outlook-for-mac)).

This version was tested against simulated Outlook windows only, not against a running Outlook. If a control doesn't match what the tool knows, it is left alone and a message says what to do. The exact rules are in [docs/modes.md](docs/modes.md).

More on how each is handled: [docs/modes.md](docs/modes.md)

## Prerequisites

- macOS
- Outlook for Mac installed, signed in and running
- [Hammerspoon](https://www.hammerspoon.org/), set to launch at login if the shortcuts should survive a restart
- Accessibility permission for Hammerspoon in `System Settings -> Privacy & Security -> Accessibility`

Install Hammerspoon with Homebrew if needed:

```bash
brew install hammerspoon
```

## Install

1. Open Hammerspoon once and turn it on in `System Settings -> Privacy & Security -> Accessibility`.
2. Copy the files. If you already have `~/.hammerspoon/init.lua`, merge this repo's `init.lua` changes instead of overwriting the file; `cp -n` below skips copying `init.lua` when one already exists.

```bash
git clone https://github.com/sebastianspicker/outlook-fontsize-shortcuts.git
cd outlook-fontsize-shortcuts
mkdir -p ~/.hammerspoon
cp -n init.lua ~/.hammerspoon/
cp outlook-font.lua ~/.hammerspoon/
cp -R outlook_font ~/.hammerspoon/
cp -n outlook-font.json ~/.hammerspoon/outlook-font.json   # optional overrides; -n keeps an existing file
```

3. Choose `Reload Config` from Hammerspoon's menubar icon. An "A" with two small triangles appears in the menubar.

### Upgrade

Copy `outlook-font.lua` and `outlook_font/` again and reload. If you never changed `init.lua`, overwrite it too; otherwise re-merge its changes. Older versions differ in these points:

- `init.lua` called `hs.application.enableSpotlightForNameSearches(true)`, which Hammerspoon remembers. If no other script of yours needs it, run `hs.application.enableSpotlightForNameSearches(false)` once in the Hammerspoon Console.
- `appNames` and `mode` in `outlook-font.json` no longer have an effect.
- Entries in `headerLabels`, `generalLabels` and `labelTexts` must match the start of a text in Outlook, no longer any part of it. For tiles the whole text must match.
- Size buttons with a text that isn't in `largerLabels` or `smallerLabels` are no longer picked by position. If you use Outlook in another language, add its words there.
- A leftover `outlook_font/util.lua` is unused and can be deleted.

### Uninstall

Delete `outlook-font.lua`, `outlook-font.json` and the `outlook_font` folder from `~/.hammerspoon/`. Remove the sections you merged from your `init.lua`, or the whole file if it came from this repo. Then reload Hammerspoon. If you don't use Hammerspoon for anything else, remove the app and its Accessibility permission as well.

## Usage

Default shortcuts:

- `Ctrl+Alt+Cmd+G`: increase text size
- `Ctrl+Alt+Cmd+K`: decrease text size
- `Ctrl+Alt+Cmd+T`: toggle between increase and decrease

You can also use the menubar item for mouse-driven control. Its Toggle entry names the direction of the next change.

Every press is answered by an overlay in the middle of the screen. (With `showOverlay` set to `false`, notifications report the result instead, and a press during a running change is ignored silently.) In Legacy Outlook it also shows the position on the size scale; New Outlook doesn't reveal it. Errors are additionally sent as a notification and written to the Hammerspoon Console.

## Configuration

`outlook-font.json` next to your `init.lua` (in Hammerspoon's config folder, normally `~/.hammerspoon/`) is optional. It accepts JSON with `//` and `/* */` comments. Keys you leave out keep their built-in defaults, which are defined in `outlook_font/config.lua`. Invalid values are reset to their defaults, and a notification lists them together with unknown keys.

| Key | Default | Purpose |
|-----|---------|---------|
| `delays.activate` / `waitInterval` / `timeout` | `0.1` / `0.05` / `3` | Seconds after activating Outlook (0 to 10) / polling interval (0.01 to 5, less than `timeout`) / wait limit for windows and panes (0.1 to 60) |
| `retry.attempts` / `interval` | `2` / `0.2` | Retries after the first attempt (0 to 10) / pause between them in seconds (0 to 10) |
| `overlayDuration`, `showOverlay` | `1.2`, `true` | Seconds a successful change stays on screen (0.1 to 30) / `false` replaces the overlay with notifications |
| `hotkeys.increase` / `decrease` / `toggle` | `ctrl+alt+cmd` + `g` / `k` / `t` | `{ "mods": [...], "key": "x" }` with mods `ctrl`, `alt`, `cmd`, `shift`; only `f1` to `f20` work without mods; set `toggle` to `false` to disable it |
| `settingsMenu`, `preferencesMenu` | `Outlook > Settings…`, `Outlook > Preferences…` | Menu paths that open the settings, tried in this order; ⌘, is sent if neither exists |
| `headerLabels`, `labelTexts` | English, German, French, Spanish | Texts that identify the settings window and the size control |
| `generalLabels`, `fontsLabels` | English, German, French, Spanish | Tiles that open the pane with the size control |
| `largerLabels`, `smallerLabels` | English, German, French, Spanish | Words on New Outlook's size buttons. The translations are unconfirmed |
| `overlayText.larger` / `smaller` | `"Larger"` / `"Smaller"` | Overlay text |

Notes:

- Arrays replace the defaults instead of extending them. To add a language, repeat the default entries as well.
- If `hotkeys.increase` or `hotkeys.decrease` is invalid, or both are the same, these two fall back to their defaults. A toggle shortcut that is already taken by one of them is turned off.
- A key name Hammerspoon does not know, or a shortcut macOS refuses, is reported in a notification and stays unbound.

The repo's [`outlook-font.json`](outlook-font.json) lists the commonly tuned keys with their default values.

If you are moving from an older legacy-only setup, see [docs/migration-from-legacy.md](docs/migration-from-legacy.md).

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| Hotkeys do nothing | Confirm Hammerspoon is running and reload its config. |
| "Permission needed" | Turn on Hammerspoon in `System Settings -> Privacy & Security -> Accessibility`. If it is already on, turn it off and on again and restart Hammerspoon. |
| "Settings didn't open" | Close Outlook's Settings window if it is open and press the shortcut again. On a slow Mac, increase `delays.timeout` in `outlook-font.json`. |
| "Settings not recognized" | Outlook's language is probably not covered. Add the texts you see in its settings window to `headerLabels` and `labelTexts`. |
| "Text size not changed" | The Hammerspoon Console says what was missing. Add the texts of the tile to `generalLabels` or `fontsLabels`, and those of the size buttons to `largerLabels` and `smallerLabels`. Accessibility Inspector shows them. |
| No overlay while Outlook is in full screen | Hide Hammerspoon's Dock icon in its preferences; its [FAQ](https://www.hammerspoon.org/faq/) names this as a requirement for drawing over full-screen apps. |
| No notifications | Allow them for Hammerspoon in `System Settings -> Notifications`. |
| Legacy behavior used to rely on `right_arrow_count` | This repo no longer uses that setting; see the migration guide. |

## Development

The code targets Lua 5.4, the version Hammerspoon embeds. You need a `luarocks` configured for Lua 5.4 and [StyLua](https://github.com/JohnnyMorganz/StyLua).

```bash
make test    # plain-Lua tests with fake Hammerspoon/Outlook objects; needs only `lua`
make tools   # installs luacheck into ./.luarocks
make check   # fmt-check + lint + test
```

## Security

See [SECURITY.md](SECURITY.md).

## Alternatives

These options cover the same need without this project.

| Project | What it is | Type | Link |
|---------|------------|------|------|
| Outlook for Mac text size | `Settings > Fonts` for the display size, `Format > Zoom` for one message | built-in | [Microsoft Support](https://support.microsoft.com/en-us/outlook/change-font-sizes-in-outlook-for-mac) |
| Outlook message zoom | `Cmd +` / `Cmd -`, message text only | built-in | [Microsoft Support](https://support.microsoft.com/en-us/accessibility/outlook/mac/use-a-screen-reader-to-zoom-in-or-out-in-outlook-for-mac) |
| macOS Zoom | System-wide zoom (Option-Command-8, after turning on `Use keyboard shortcuts to zoom` in the Accessibility settings) | built-in | [Apple Support](https://support.apple.com/guide/mac-help/zoom-in-on-your-mac-screen-mchl779716b8/mac) |

This is an independent project. It is not affiliated with or endorsed by Microsoft; Outlook is a trademark of Microsoft.
