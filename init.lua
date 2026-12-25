-- ~/.hammerspoon/init.lua
--
-- Text Size for Outlook (outlook-fontsize-shortcuts)
--
-- Copy this file (along with outlook-font.lua and the outlook_font/ directory)
-- into ~/.hammerspoon/ and reload Hammerspoon.
--
-- If you already have an init.lua, add the sections below to yours and keep their
-- order: each one uses what the sections before it define.

--------------------------------------------------------------------------------
-- 1) Load the module and its config (outlook-font.json next to this file)
--------------------------------------------------------------------------------
local of = require("outlook-font")
of.loadConfig()

--------------------------------------------------------------------------------
-- 2) Bind the shortcuts
--    Defaults (override in outlook-font.json):
--      Ctrl+Alt+Cmd+G  ->  Larger text
--      Ctrl+Alt+Cmd+K  ->  Smaller text
--      Ctrl+Alt+Cmd+T  ->  Toggle (alternates larger/smaller)
--    The overlay confirms a change. `report` sends a notification instead if
--    "showOverlay" is false.
--------------------------------------------------------------------------------
local function report(ok)
    if ok and not of.cfg.showOverlay then
        of.notify(of.name, of.toggleState and "Text is larger." or "Text is smaller.")
    end
end

local shortcuts = of.bindHotkeys({
    increase = of.cfg.hotkeys.increase,
    decrease = of.cfg.hotkeys.decrease,
    toggle = of.cfg.hotkeys.toggle,
    onComplete = report,
})

--------------------------------------------------------------------------------
-- 3) Build the menu. It is a function, so the Toggle item always names its next
--    direction. Only shortcuts that are really set are shown.
--------------------------------------------------------------------------------
local function outlookFontItems()
    local function title(text, shortcut)
        return shortcut and (text .. "  " .. shortcut) or text
    end
    local next_size = of.toggleState and "Smaller" or "Larger"
    return {
        { title = of.name, disabled = true },
        {
            title = title("Larger Text Size", shortcuts.increase),
            fn = function()
                of.adjustTextSize(true, report)
            end,
        },
        {
            title = title("Smaller Text Size", shortcuts.decrease),
            fn = function()
                of.adjustTextSize(false, report)
            end,
        },
        {
            title = title("Toggle Text Size (Next: " .. next_size .. ")", shortcuts.toggle),
            fn = function()
                of.toggleTextSize(report)
            end,
        },
        { title = "-" },
        { title = "Reload Config", fn = hs.reload },
    }
end

--------------------------------------------------------------------------------
-- 4) Create the menubar item. It must live in a global: Hammerspoon removes a
--    menubar item once its object is garbage-collected, and locals of this file
--    go out of scope when it finishes loading.
--------------------------------------------------------------------------------
outlookFontMenu = hs.menubar.new()
if outlookFontMenu then
    local icon = of.menubarIcon()
    if icon then
        outlookFontMenu:setIcon(icon, true)
    else
        outlookFontMenu:setTitle("A")
    end
    outlookFontMenu:setTooltip(of.name .. ": change the text display size")
    outlookFontMenu:setMenu(outlookFontItems)
else
    of.notify(of.name, "The menubar item could not be created. The shortcuts still work.")
end
