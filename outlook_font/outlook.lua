-- Outlook concern: one attempt to change the text display size through Outlook's settings window.
local ax = require("outlook_font.ax")

local M = {}

local BUNDLE_ID = "com.microsoft.Outlook"

-- Every failure has a short title and one next step.
local function failure(title, message)
    return { title = title, message = message }
end

local BY_HAND = "Change it in Outlook's settings, under Text display size."
local FAIL = {
    not_responding = failure("Outlook isn't responding", "Wait a moment, then press the shortcut again."),
    no_window = failure("Settings didn't open", "Close Outlook's Settings window if it is open, then try again."),
    unknown_window = failure(
        "Settings not recognized",
        "Close the window Outlook opened. For other languages, see Troubleshooting in the README."
    ),
    no_pane = failure("Text size not changed", "The size control didn't appear. " .. BY_HAND),
    no_control = failure("Text size not changed", "No size control found. " .. BY_HAND),
    unconfirmed = failure("Check the text size", "Outlook didn't confirm the change. Look before you try again."),
    at_max = failure("Largest size", "Outlook has no larger text display size."),
    at_min = failure("Smallest size", "Outlook has no smaller text display size."),
}
M.FAIL = FAIL

-- The settings pane that last had the size control ("general" or "fonts"), until Hammerspoon reloads.
local known_pane = nil

function M.find_app(deps)
    -- By bundle id only: a search by name also matches other apps and window titles.
    return deps.application.applicationsForBundleID(BUNDLE_ID)[1]
end

function M.ax_app(deps, app)
    return deps.axuielement.applicationElement(app)
end

-- Outlook's windows, or nil if they could not be read.
local function read_windows(ax_app)
    local ok, windows = pcall(function()
        return ax_app:attributeValue("AXWindows")
    end)
    if ok and type(windows) == "table" then
        return windows
    end
    return nil
end

-- Windows in `current` that are not in `before` (accessibility elements compare with ==).
local function new_windows(before, current)
    local found = {}
    for _, window in ipairs(current) do
        local known = false
        for _, old in ipairs(before) do
            known = known or window == old
        end
        if not known then
            table.insert(found, window)
        end
    end
    return found
end

-- Settings windows show the settings header or the size label. A window with neither counts only if
-- it has a single slider and nothing to read or write mail in.
local function is_settings(nodes, cfg)
    if #ax.labels(nodes, cfg.headerLabels) > 0 or #ax.labels(nodes, cfg.labelTexts) > 0 then
        return true
    end
    return ax.only_slider(nodes) ~= nil and ax.count(nodes, "AXTextArea") + ax.count(nodes, "AXWebArea") == 0
end

-- hs.axuielement's performAction returns the element on success, false on kAXErrorCannotComplete
-- (which includes timeouts where the press still lands), and nil + error otherwise.
local function press(element)
    local ok, result = pcall(function()
        return element:performAction("AXPress")
    end)
    return ok and result or nil, ok and result == false
end

-- Closes `window` itself. Cmd+W is only a fallback: it hits whatever window has focus, so it is sent
-- only when this window has it and its close button is missing or certainly failed.
local function close_window(deps, app, window)
    local button = window:attributeValue("AXCloseButton")
    if button then
        local pressed, unconfirmed = press(button)
        if pressed or unconfirmed then
            return
        end
    end
    if M.ax_app(deps, app):attributeValue("AXFocusedWindow") == window then
        deps.eventtap.keyStroke({ "cmd" }, "w", nil, app)
    end
end

-- Performs ONE attempt and calls done(outcome) exactly once. outcome:
--   ok         true if the size changed
--   title, message   what went wrong and what to do next (ok = false)
--   detail     technical reason for the console, or nil
--   retryable  true if nothing changed and another attempt may work
--   at_limit   true if the size was already the largest or smallest
--   position   { value, min, max } of the slider after the attempt, or nil if unknown
function M.attempt(deps, cfg, app, is_plus, done)
    local finished = false
    local window = nil
    local mutated = false

    local function finish(outcome)
        if finished then
            return
        end
        if window then
            pcall(close_window, deps, app, window)
        end
        finished = true
        done(outcome)
    end

    local function fail(reason, options)
        options = options or {}
        finish({
            ok = false,
            title = reason.title,
            message = reason.message,
            detail = options.detail,
            retryable = (options.retryable and not mutated) or false,
            at_limit = options.at_limit or false,
            position = options.position,
        })
    end

    -- Wraps a callback so an unexpected error ends the attempt (retryable only before the change).
    -- Errors raised by done() itself are passed on, so they show up in the Hammerspoon console.
    local function guarded(fn)
        return function(...)
            local ok, err = pcall(fn, ...)
            if not ok then
                if finished then
                    error(err, 0)
                end
                fail(mutated and FAIL.unconfirmed or FAIL.no_control, { retryable = true, detail = tostring(err) })
            end
        end
    end

    -- Polls check() until it returns a value, then calls on_ready(value); on_timeout() after the timeout.
    local function wait_for(check, on_ready, on_timeout)
        local deadline = deps.timer.secondsSinceEpoch() + cfg.delays.timeout
        local value, poll_error, timed_out
        deps.timer.waitUntil(
            function()
                local ok, result = pcall(check)
                if not ok then
                    poll_error = result
                else
                    value = result
                end
                timed_out = deps.timer.secondsSinceEpoch() > deadline
                return poll_error ~= nil or value or timed_out
            end,
            guarded(function()
                if poll_error ~= nil then
                    error(poll_error, 0)
                elseif value then
                    on_ready(value)
                else
                    on_timeout()
                end
            end),
            cfg.delays.waitInterval
        )
    end

    local function move_slider(slider)
        local value = slider:attributeValue("AXValue")
        local min = slider:attributeValue("AXMinValue")
        local max = slider:attributeValue("AXMaxValue")
        if type(value) ~= "number" or type(min) ~= "number" or type(max) ~= "number" then
            fail(FAIL.no_control, { retryable = true, detail = "the slider range is not readable" })
            return
        end
        local target = is_plus and math.min(value + 1, max) or math.max(value - 1, min)
        if target == value then
            local position = { value = value, min = min, max = max }
            fail(is_plus and FAIL.at_max or FAIL.at_min, { at_limit = true, position = position })
            return
        end
        mutated = true
        if not slider:setAttributeValue("AXValue", target) then
            fail(FAIL.unconfirmed, { detail = "setting the slider failed" })
            return
        end
        -- Setting a value that Outlook ignores raises no error, so wait until the slider has moved.
        wait_for(function()
            local current = slider:attributeValue("AXValue")
            return type(current) == "number" and current ~= value and current or nil
        end, function(current)
            finish({ ok = true, position = { value = current, min = min, max = max } })
        end, function()
            fail(FAIL.unconfirmed, { detail = "the slider did not move" })
        end)
    end

    local function press_size_button(button)
        if button:attributeValue("AXEnabled") == false then
            fail(is_plus and FAIL.at_max or FAIL.at_min, { at_limit = true })
            return
        end
        -- Once pressed, never retry: a timeout does not prove that the press failed.
        mutated = true
        if not press(button) then
            fail(FAIL.unconfirmed, { detail = "pressing the size button was not confirmed" })
            return
        end
        finish({ ok = true })
    end

    local words = {
        { larger = cfg.largerLabels, smaller = cfg.smallerLabels },
        -- Older configs named the buttons through the overlay text.
        { larger = { cfg.overlayText.larger }, smaller = { cfg.overlayText.smaller } },
    }

    local function use(control)
        if control.slider then
            move_slider(control.slider)
        else
            press_size_button(control.button)
        end
    end

    -- Opens the pane with the size control: General in New Outlook, Fonts in Legacy Outlook.
    -- Returns the pane that was opened and the other one if its tile exists too.
    local function open_pane(nodes, first)
        local tiles = {
            general = ax.tiles(nodes, cfg.generalLabels),
            fonts = ax.tiles(nodes, cfg.fontsLabels),
        }
        for _, pane in ipairs({ first, first == "general" and "fonts" or "general" }) do
            for _, tile in ipairs(tiles[pane]) do
                local pressed, unconfirmed = press(tile.element)
                if pressed or unconfirmed then
                    local other = pane == "general" and "fonts" or "general"
                    return pane, #tiles[other] > 0 and other or nil
                end
            end
        end
        local tile = ax.unlabelled_before(nodes, cfg.headerLabels)
        if tile and press(tile.element) then
            return "general", nil
        end
        return nil
    end

    local function change_size(nodes, first_pane)
        local control = ax.size_control(nodes, cfg.labelTexts, words, is_plus)
        local label_visible = #ax.labels(nodes, cfg.labelTexts) > 0
        control = control or (not label_visible and ax.only_slider(nodes))
        if control then
            use(control)
            return
        end

        local pane, other
        if not label_visible then
            pane, other = open_pane(nodes, known_pane or first_pane)
            if not pane then
                fail(FAIL.no_pane, { retryable = true, detail = "no General or Fonts tile found" })
                return
            end
        end

        local unknown = {}
        wait_for(function()
            local current = ax.snapshot(window)
            local found
            found, unknown = ax.size_control(current, cfg.labelTexts, words, is_plus)
            -- A slider that is not beside the size label is trusted in the Fonts pane only.
            local fonts = pane == "fonts" or (not pane and first_pane == "fonts")
            return found or (fonts and ax.only_slider(current))
        end, function(found)
            known_pane = pane or known_pane
            use(found)
        end, function()
            -- Try the other pane once; if that fails too, start over with the next shortcut.
            local try_other = other ~= nil and known_pane == nil
            known_pane = try_other and other or nil
            if unknown and #unknown > 0 then
                local names = '"' .. table.concat(unknown, '", "') .. '"'
                fail(FAIL.no_control, {
                    retryable = try_other,
                    detail = "buttons not recognized: " .. names .. "; add them to largerLabels and smallerLabels",
                })
            else
                fail(FAIL.no_pane, { retryable = try_other, detail = "no size control in the settings pane" })
            end
        end)
    end

    local function select_menu(path)
        local ok, selected = pcall(function()
            return app:selectMenuItem(path)
        end)
        return ok and selected == true
    end

    guarded(function()
        local ax_app = M.ax_app(deps, app)
        local before = ax_app and read_windows(ax_app)
        if not before then
            -- Without this list, open mail windows would look new.
            fail(FAIL.not_responding, { retryable = true, detail = "Outlook's windows could not be read" })
            return
        end

        local first_pane = "general"
        if not select_menu(cfg.settingsMenu) then
            if select_menu(cfg.preferencesMenu) then
                first_pane = "fonts"
            else
                -- Translated menus match neither name; Cmd+, opens the settings in every language.
                deps.eventtap.keyStroke({ "cmd" }, ",", nil, app)
            end
        end

        local unrecognized = false
        wait_for(function()
            local opened = new_windows(before, read_windows(ax_app) or before)
            unrecognized = #opened > 0
            for _, candidate in ipairs(opened) do
                local nodes = ax.snapshot(candidate)
                if is_settings(nodes, cfg) then
                    window = candidate
                    return nodes
                end
            end
            return nil
        end, function(nodes)
            change_size(nodes, first_pane)
        end, function()
            fail(unrecognized and FAIL.unknown_window or FAIL.no_window)
        end)
    end)()
end

return M
