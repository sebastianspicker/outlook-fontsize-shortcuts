# Outlook Versions

`outlook-fontsize-shortcuts` drives New and Legacy Outlook through one runtime and detects the version automatically.

## Detection

The settings window's content decides what is done, not the name of the menu entry, because Legacy Outlook has used both `Preferences…` and `Settings…`.

- A size control beside the text `Text display size` is used directly: a slider (Legacy) or two buttons (New).
- Otherwise a pane is opened first. After `Outlook > Settings…` or `⌘,` that is `General`, where New Outlook has the buttons. After `Outlook > Preferences…` it is `Fonts`, where Legacy Outlook has the slider.
- If that pane has no size control and the other tile exists, the retry opens the other pane. The pane that worked is tried first until Hammerspoon reloads.

## What happens on each shortcut

What happens between pressing `Ctrl+Alt+Cmd+G` and the overlay appearing?

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant api as outlook-font.lua
    participant olk as outlook.lua
    participant app as Outlook
    participant fb as feedback.lua
    U->>api: Ctrl+Alt+Cmd+G
    api-)fb: overlay "Larger…"
    api->>app: activate()
    api->>olk: attempt(isPlus) after delays.activate
    olk->>app: Settings… / Preferences… / ⌘,
    loop every delays.waitInterval
        olk->>app: read AXWindows
    end
    opt size control not visible yet
        olk->>app: AXPress General or Fonts tile
    end
    alt slider
        olk->>app: set AXValue ±1
    else buttons
        olk->>app: AXPress larger/smaller button
    end
    olk->>app: AXPress close button
    olk-->>api: done(outcome)
    opt retryable failure
        api->>olk: attempt again after retry.interval
    end
    api-)fb: overlay with the result
```

Steps 2–4 run in [`outlook-font.lua`](../outlook-font.lua) (`adjustTextSize` → `start_change`). A second shortcut pressed while one is running changes nothing and is answered with "Still changing". Steps 5–10 are `attempt` in [`outlook_font/outlook.lua`](../outlook_font/outlook.lua). The outcome (11) says what happened, whether a retry is safe and, for a slider, the new position; step 12 only happens on retryable failures. The numbered list below spells out each rule.

1. Before anything opens, Hammerspoon's Accessibility permission and Outlook's list of open windows are checked. Outlook is found by its bundle id only.
2. Settings are opened with the `settingsMenu` entry, then the `preferencesMenu` entry. If neither exists (for example in a translated menu), `⌘,` is sent, which opens an app's settings in every language.
3. Only a window that appears after that is used, and only if a text in it starts with one of `headerLabels` or `labelTexts`. A window without them counts only if it has exactly one slider and no area for reading or writing mail. If Settings is already open, close it first; otherwise the attempt times out.
4. A size button is pressed only if one of its texts matches `largerLabels` or `smallerLabels`. Two buttons without any text next to the size label are told apart by position: smaller first. Buttons with other texts are never pressed; the Hammerspoon Console lists them. Controls separated from the size label by another text belong to something else and are ignored. The window's own close, minimize and zoom buttons are ignored.
5. The slider next to the size label is moved, and the change counts only once the slider reports a new value. A slider that isn't next to the label is used only in Legacy's Fonts pane or in a window without the label, and only if it is the window's only one.
6. A tile is pressed if its whole text is one of `generalLabels` or `fontsLabels`. If there is none, the element right before the settings header is pressed, provided it has no text at all: Outlook's General tile sits there.
7. The settings window is closed with its own close button. If it has none, or pressing it certainly failed, `Cmd+W` is sent to Outlook, only if the settings window is Outlook's focused window, so a mail window is never closed.
8. Failures before the size actually changes are retried up to `retry.attempts` times. Once a size button was pressed or the slider moved at all, nothing is retried, even if Accessibility reported a timeout or an error, since the change may have landed anyway. So a shortcut never changes the size twice.
9. Waiting longer than `delays.timeout` for the window ends the attempt without retrying. For the pane, only the other pane is tried once.
10. At the smallest or largest size (the slider is at its end, or the size button is disabled) nothing changes, and the overlay says so. The toggle shortcut then goes the other way next time.

The legacy-only runtime that navigated with arrow keys (`right_arrow_count`) was replaced by this single Accessibility-driven runtime; see [migration-from-legacy.md](migration-from-legacy.md).
