# Migration From Older Legacy-Only Setups

If you previously used a legacy-only version of this tool, move to this repo as follows.

## Files

Old setup:

- `init.lua`
- `outlook_legacy_fontsize.lua`

Current setup:

- `init.lua`
- `outlook-font.lua`
- `outlook_font/`
- optional `outlook-font.json`

## Steps

1. Back up `~/.hammerspoon/init.lua`. It still loads the old script, and the install command does not overwrite it.
2. Replace it with this repo's `init.lua`. If it also contains other scripts of yours, remove only the lines for `outlook_legacy_fontsize` and add the sections of this repo's `init.lua` instead.
3. Copy `outlook-font.lua` and `outlook_font/` as described in the [README](../README.md#install).
4. Delete `outlook_legacy_fontsize.lua` and reload Hammerspoon.

## Config mapping

Legacy-only config:

- `right_arrow_count`
- `delays_us`
- `timeout_seconds`
- `hotkeys.*.position`

Current config:

- `delays.timeout`, `delays.waitInterval`, `delays.activate`
- `retry.attempts`, `retry.interval`
- `hotkeys.increase`, `hotkeys.decrease`, `hotkeys.toggle`

All times are in seconds. Divide the old `delays_us` values by 1,000,000.

## What changed

- You no longer need `right_arrow_count`. The current runtime finds the legacy slider directly through Accessibility APIs in the Fonts pane instead of navigating tabs with arrow keys.
- You no longer set slider positions directly. `increase` and `decrease` move one step at a time.
- New and Legacy Outlook are detected automatically.

## Example `outlook-font.json`

```jsonc
{
  "delays": {
    "timeout": 5
  },
  "hotkeys": {
    "increase": { "mods": ["ctrl", "alt", "cmd"], "key": "g" },
    "decrease": { "mods": ["ctrl", "alt", "cmd"], "key": "k" },
    "toggle": { "mods": ["ctrl", "alt", "cmd"], "key": "t" }
  }
}
```
