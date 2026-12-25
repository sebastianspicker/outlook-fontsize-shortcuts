-- ~/.hammerspoon/outlook-font.lua
--[[
outlook-font: Hammerspoon module that changes the "Text display size" of New and
Legacy Outlook for Mac.

This file is the public API (`require("outlook-font")`) and the runtime policy:
config loading, the busy guard, retries, toggle state and what the user is told.
Outlook UI automation lives in outlook_font/outlook.lua, configuration in
outlook_font/config.lua, drawing and notifications in outlook_font/feedback.lua.
It only runs inside Hammerspoon: the hs.* modules are read when it loads.
--]]

local config = require("outlook_font.config")
local feedback = require("outlook_font.feedback")
local outlook = require("outlook_font.outlook")

local M = {}

-- Public state. `cfg` is replaced by loadConfig(); `toggleState` is the direction
-- of the last successful change, or of the last press that hit a size limit
-- (true = larger). `name` is the product name shown to the user.
M.cfg = config.defaults()
M.toggleState = false
M.name = feedback.NAME

-- Seconds an overlay stays; a successful change uses cfg.overlayDuration.
local LIMIT_SECONDS = 3
local ERROR_SECONDS = 10
-- More steps than this do not fit the overlay's scale.
local MAX_SCALE_STEPS = 8

local deps = {
    application = hs.application,
    axuielement = hs.axuielement,
    canvas = hs.canvas,
    eventtap = hs.eventtap,
    host = hs.host,
    hotkey = hs.hotkey,
    json = hs.json,
    notify = hs.notify,
    screen = hs.screen,
    timer = hs.timer,
}
local fb = feedback.new(deps)
local config_loaded = false
local busy = false
-- Hammerspoon stops a timer whose userdata is garbage-collected, so the pending one stays referenced.
local pending = {} -- luacheck: ignore 241 (written only to hold the reference)

-- Never raises: a failed notification must not leave a change unfinished.
local function send(title, message, keep)
    print(string.format("%s: %s", title, message))
    local ok, err = pcall(fb.notify, title, message, keep)
    if not ok then
        print(string.format("%s: the notification failed: %s", title, err))
    end
end

-- Shows a short notification.
function M.notify(title, message)
    send(title, message, false)
end

-- Problems stay in Notification Center until the user removes them.
local function notify_problem(message)
    send(M.name, message, true)
end

--------------------------------------------------------------------------------
-- Feedback
--------------------------------------------------------------------------------
-- Shows a panel; false if the overlay is off or cannot be drawn. Never raises: a broken
-- overlay must not affect the size change.
local function show(panel, seconds)
    if not M.cfg.showOverlay then
        return false
    end
    local ok, shown = pcall(fb.overlay, panel, seconds)
    if not ok then
        print(M.name .. ": the overlay failed: " .. tostring(shown))
    end
    return ok and shown
end

-- Errors use both: the overlay is not read by VoiceOver, and notifications can be turned off.
local function report_error(title, message, detail)
    if detail then
        print(string.format("%s: %s", M.name, detail))
    end
    show({ title = title, detail = message, wide = true }, ERROR_SECONDS)
    notify_problem(title .. ". " .. message)
end

-- { current, count } for a slider with a few whole steps, otherwise nil.
local function scale_steps(position)
    if not position then
        return nil
    end
    local current, count = position.value - position.min + 1, position.max - position.min + 1
    if current % 1 ~= 0 or count % 1 ~= 0 or count < 2 or count > MAX_SCALE_STEPS then
        return nil
    end
    return { math.tointeger(current), math.tointeger(count) }
end

local function direction_text(is_plus)
    return is_plus and M.cfg.overlayText.larger or M.cfg.overlayText.smaller
end

local function result_panel(is_plus, title, position, no_scale_detail)
    local steps = scale_steps(position)
    return {
        title = title,
        detail = steps and string.format("Step %d of %d", steps[1], steps[2]) or no_scale_detail,
        steps = steps,
        direction = is_plus and "larger" or "smaller",
    }
end

--------------------------------------------------------------------------------
-- Config
--------------------------------------------------------------------------------
-- Loads the config file once; later calls are no-ops (use hs.reload() to re-read).
function M.loadConfig()
    if config_loaded then
        return
    end
    config_loaded = true

    local cfg, problems = config.load({
        path = hs.configdir .. "/outlook-font.json",
        decode = deps.json.decode,
    })
    if cfg then
        M.cfg = cfg
    end
    for _, problem in ipairs(problems) do
        notify_problem(problem)
    end
end

--------------------------------------------------------------------------------
-- Text size changes
--------------------------------------------------------------------------------
-- Runs the synchronous part of adjustTextSize with `busy` already set.
local function start_change(is_plus, callback)
    M.loadConfig()

    local app = outlook.find_app(deps)
    if not app then
        report_error("Outlook isn't running", "Open Outlook, then press the shortcut again.")
        return false
    end
    if not hs.accessibilityState() then
        report_error(
            "Permission needed",
            "Turn on Hammerspoon in System Settings > Privacy & Security > Accessibility."
        )
        return false
    end

    local function finish(ok)
        busy = false
        if type(callback) == "function" then
            callback(ok)
        end
    end

    local first_failure
    local function run_attempt(attempt)
        outlook.attempt(deps, M.cfg, app, is_plus, function(outcome)
            if outcome.ok then
                M.toggleState = is_plus
                show(
                    result_panel(is_plus, direction_text(is_plus), outcome.position, "Text display size"),
                    M.cfg.overlayDuration
                )
                finish(true)
            elseif outcome.at_limit then
                -- Flip the toggle so the next toggle goes the other way instead of hitting the same limit.
                M.toggleState = is_plus
                local panel = result_panel(is_plus, outcome.title, outcome.position, "Nothing changed")
                if not show(panel, LIMIT_SECONDS) then
                    M.notify(M.name, outcome.title .. ". " .. outcome.message)
                end
                finish(false)
            elseif outcome.retryable and attempt <= M.cfg.retry.attempts then
                first_failure = first_failure or outcome
                pending.timer = deps.timer.doAfter(M.cfg.retry.interval, function()
                    run_attempt(attempt + 1)
                end)
            else
                -- If the window of a failed attempt is still open, no new one appears. Then the
                -- first failure is the real reason.
                local no_window = outcome.title == outlook.FAIL.no_window.title
                local cause = no_window and first_failure or outcome
                report_error(cause.title, cause.message, cause.detail)
                finish(false)
            end
        end)
    end

    show({
        title = direction_text(is_plus) .. "…",
        detail = "Changing now",
        direction = is_plus and "larger" or "smaller",
    })
    app:activate()
    pending.timer = deps.timer.doAfter(M.cfg.delays.activate, function()
        run_attempt(1)
    end)
    return true
end

-- Starts an asynchronous change. Returns false (without calling `callback`) when it
-- cannot start: another change is running, Outlook is not running, or Accessibility
-- access is not granted. Otherwise returns true and calls
-- `callback(ok)` exactly once when the change finished.
function M.adjustTextSize(isPlus, callback)
    if busy then
        -- Stays until the running change replaces it with its result.
        show({ title = "Still changing", detail = "Press again in a moment" })
        return false
    end
    busy = true

    local ok, started = pcall(start_change, isPlus, callback)
    if not ok or not started then
        busy = false
    end
    if not ok then
        fb.dismiss()
        -- The error still reaches the Hammerspoon console.
        error(started, 0)
    end
    return started
end

-- Changes the size in the opposite direction of the last successful change.
function M.toggleTextSize(callback)
    return M.adjustTextSize(not M.toggleState, callback)
end

--------------------------------------------------------------------------------
-- Hotkeys and menubar
--------------------------------------------------------------------------------
-- mapping = { increase = {mods, key}, decrease = {mods, key}, toggle = {mods, key} | false | nil,
--             onComplete = function(ok, direction) } with direction "increase" | "decrease" | "toggle".
-- A binding that is invalid or refused by macOS is reported and skipped.
-- Returns the active shortcuts as text, for example { increase = "⌃⌥⌘G" }.
function M.bindHotkeys(mapping)
    local active = {}
    if type(mapping) ~= "table" then
        notify_problem("No shortcuts set: bindHotkeys needs a table. Check init.lua.")
        return active
    end

    local on_complete = type(mapping.onComplete) == "function" and mapping.onComplete or nil
    local function reporter(direction)
        return function(ok)
            if on_complete then
                on_complete(ok, direction)
            end
        end
    end

    local function bind(name, fn)
        local binding = mapping[name]
        local shortcut = config.shortcut_text(binding, true)
        if not shortcut then
            notify_problem(string.format("The %s shortcut needs known mods and a key. Check init.lua.", name))
            return
        end
        -- bind raises for an unknown key and returns nil if macOS refuses the shortcut.
        local ok, result = pcall(deps.hotkey.bind, binding.mods, binding.key, fn)
        if ok and result then
            active[name] = shortcut
        else
            local reason = ok and "macOS or another app may already use it" or tostring(result)
            notify_problem(string.format("The %s shortcut %s was not set: %s.", name, shortcut, reason))
        end
    end

    bind("increase", function()
        M.adjustTextSize(true, reporter("increase"))
    end)
    bind("decrease", function()
        M.adjustTextSize(false, reporter("decrease"))
    end)
    if mapping.toggle then
        bind("toggle", function()
            M.toggleTextSize(reporter("toggle"))
        end)
    end
    return active
end

-- The menubar icon as an hs.image template, or nil if it cannot be drawn.
function M.menubarIcon()
    return feedback.menubar_icon(deps.canvas)
end

return M
