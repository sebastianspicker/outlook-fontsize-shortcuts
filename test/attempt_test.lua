-- Tests for the whole module against fake Hammerspoon and Outlook objects.
-- Run from the repo root: lua test/attempt_test.lua
package.path = "./?.lua;./test/?.lua;" .. package.path

local fake = require("fake_hammerspoon")
local el, set_children = fake.el, fake.set_children

local tests = {}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function text(value)
    return el({ AXRole = "AXStaticText", AXValue = value })
end

local function button(title, attrs)
    local all = { AXRole = "AXButton", AXTitle = title }
    for name, value in pairs(attrs or {}) do
        all[name] = value
    end
    return el(all)
end

local function group(children)
    return el({ AXRole = "AXGroup" }, children)
end

local function slider(value, max)
    return el({ AXRole = "AXSlider", AXValue = value, AXMinValue = 0, AXMaxValue = max or 2 })
end

-- A window with real title-bar buttons. `world.close` runs when its close button is pressed.
local function window(children, title)
    local close = button(nil, { AXSubrole = "AXCloseButton" })
    local minimize = button(nil, { AXSubrole = "AXMinimizeButton" })
    local zoom = button(nil, { AXSubrole = "AXZoomButton" })
    local all = table.move(children, 1, #children, 4, { close, minimize, zoom })
    local win = el({ AXRole = "AXWindow", AXTitle = title or "Settings", AXCloseButton = close }, all)
    win.close, win.minimize, win.zoom = close, minimize, zoom
    return win
end

local function size_window(smaller, larger, label)
    return window({ group({ text(label or "Text display size"), smaller, larger }) })
end

-- A world whose close buttons work.
local function world(opts)
    local w = fake.new(opts)
    for _, set in ipairs({ opts.menus or {}, { opts.shortcut } }) do
        for _, win in pairs(set) do
            if type(win) == "table" and win.close and not win.close.on_press then
                win.close.on_press = function()
                    w.close(win)
                    return true
                end
            end
        end
    end
    return w
end

-- Loads the module, runs one change to its end and returns the callback results and the module.
local function change(w, is_plus, of)
    of = of or w.load()
    local results = {}
    w.started = of.adjustTextSize(is_plus, function(ok)
        table.insert(results, ok)
    end)
    w.run()
    w.restore_print()
    return results, of
end

local function eq(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what or "value", tostring(expected), tostring(actual)), 2)
    end
end

local function calls(element)
    return table.concat(element.calls, ",")
end

local function has(haystack, needle)
    if not haystack:find(needle, 1, true) then
        error(string.format("%q not found in %q", needle, haystack), 2)
    end
end

local function last_overlay(w)
    local all = w.overlays()
    return all[#all] or ""
end

local function new_outlook(opts)
    local smaller, larger = button("Smaller"), button("Larger")
    opts = opts or {}
    opts.menus = { ["Settings…"] = size_window(smaller, larger) }
    return world(opts), smaller, larger
end

local function legacy(value, opts)
    local s = slider(value)
    opts = opts or {}
    opts.menus = { ["Preferences…"] = window({ s }, "Preferences") }
    return world(opts), s
end

--------------------------------------------------------------------------------
-- New Outlook: size buttons
--------------------------------------------------------------------------------
function tests.new_increase_presses_larger_and_closes()
    local w, smaller, larger = new_outlook()
    local results = change(w, true)
    eq(#results, 1, "callbacks")
    eq(results[1], true)
    eq(calls(larger), "action:AXPress")
    eq(calls(smaller), "")
    eq(#w.windows, 0, "open windows")
    eq(#w.keys, 0, "keys")
    eq(w.activated, 1, "activated")
end

function tests.new_decrease_presses_smaller()
    local w, smaller, larger = new_outlook()
    eq(change(w, false)[1], true)
    eq(calls(smaller), "action:AXPress")
    eq(calls(larger), "")
end

function tests.buttons_are_found_in_any_order_and_by_description()
    for _, is_plus in ipairs({ true, false }) do
        local larger, smaller =
            button("", { AXDescription = "Larger" }), button("", { AXDescription = "Smaller", AXValue = 3 })
        local w = world({ menus = { ["Settings…"] = size_window(larger, smaller) } })
        eq(change(w, is_plus)[1], true)
        eq(calls(is_plus and larger or smaller), "action:AXPress")
        eq(calls(is_plus and smaller or larger), "")
    end
end

function tests.buttons_wrapped_one_per_group_are_found()
    local smaller, larger = button("-"), button("+")
    local w = world({ menus = { ["Settings…"] = size_window(group({ smaller }), group({ larger })) } })
    eq(change(w, true)[1], true)
    eq(calls(larger), "action:AXPress")
end

function tests.two_buttons_without_text_are_picked_by_position()
    for _, is_plus in ipairs({ true, false }) do
        local first, second = button(nil), button(nil)
        local w = world({ menus = { ["Settings…"] = size_window(first, second) } })
        eq(change(w, is_plus)[1], true)
        eq(calls(is_plus and second or first), "action:AXPress")
        eq(calls(is_plus and first or second), "")
    end
end

function tests.unknown_button_texts_are_never_pressed()
    local first, second = button("Suurempi"), button("Pienempi")
    local w = world({ menus = { ["Settings…"] = size_window(first, second) } })
    eq(change(w, true)[1], false)
    eq(calls(first) .. calls(second), "")
    has(table.concat(w.log, "\n"), '"Suurempi", "Pienempi"')
    has(w.note_text(), "Text size not changed")
end

function tests.title_bar_buttons_are_never_pressed()
    -- The size control is something this module does not know.
    local win = window({ group({ text("Text display size"), el({ AXRole = "AXRadioGroup" }) }) })
    win.minimize.attrs.AXDescription = "Make the window smaller"
    local w = world({ menus = { ["Settings…"] = win } })
    eq(change(w, false)[1], false)
    eq(calls(win.minimize) .. calls(win.zoom), "")
    eq(calls(win.close), "action:AXPress", "closed once, after the failure")
end

function tests.an_unrelated_slider_is_not_used_instead_of_unknown_buttons()
    local s = slider(1)
    local buttons = group({ text("Text display size"), button("Suurempi"), button("Pienempi") })
    local w = world({ menus = { ["Settings…"] = window({ buttons, group({ s }) }) } })
    eq(change(w, true)[1], false)
    eq(calls(s), "")
end

function tests.matching_words_elsewhere_in_the_window_are_ignored()
    -- First with unknown size buttons, then with buttons that have not appeared yet.
    for _, own in ipairs({ { button("Suurempi"), button("Pienempi") }, {} }) do
        local contrast, s = button("Increase contrast"), slider(1)
        local win = window({
            group({ text("Text display size"), table.unpack(own) }),
            group({ text("Appearance"), contrast, s }),
        })
        local w = world({ menus = { ["Settings…"] = win } })
        eq(change(w, true)[1], false)
        eq(calls(contrast) .. calls(s), "")
    end
end

function tests.controls_in_a_flat_pane_are_found()
    local other, larger = button("Increase spacing"), button("Larger")
    local win = window({
        text("Density"),
        other,
        text("Text display size"),
        button("Smaller"),
        larger,
        text("Sound"),
        button("Increase volume"),
    })
    local w = world({ menus = { ["Settings…"] = win } })
    eq(change(w, true)[1], true)
    eq(calls(larger), "action:AXPress")
    eq(calls(other), "")
end

function tests.a_button_that_mentions_both_directions_is_not_pressed()
    local both, larger = button("Larger or smaller text"), button("Larger")
    local w = world({ menus = { ["Settings…"] = window({ group({ text("Text display size"), both, larger }) }) } })
    eq(change(w, true)[1], true)
    eq(calls(both), "")
    eq(calls(larger), "action:AXPress")
end

function tests.disabled_button_reports_the_limit()
    local smaller, larger = button("Smaller"), button("Larger", { AXEnabled = false })
    local w = world({ menus = { ["Settings…"] = size_window(smaller, larger) } })
    local results, of = change(w, true)
    eq(results[1], false)
    eq(of.toggleState, true, "toggle goes the other way next")
    eq(calls(larger), "")
    has(last_overlay(w), "Largest size")
    eq(#w.notes, 0, "notifications")
end

function tests.unconfirmed_press_is_not_retried()
    for _, result in ipairs({ "false", "nil" }) do
        local w, _, larger = new_outlook()
        larger.on_press = function()
            if result == "false" then
                return false
            end
            return nil, "error"
        end
        eq(change(w, true)[1], false)
        eq(calls(larger), "action:AXPress", "presses")
        has(w.note_text(), "Check the text size")
    end
end

function tests.localized_labels_are_found()
    for _, label in ipairs({ "Textanzeigegröße", "Größe der Textanzeige", "Taille d\u{2019}affichage du texte:" }) do
        local larger = button("Larger")
        local w = world({ menus = { ["Settings…"] = size_window(button("Smaller"), larger, label) } })
        eq(change(w, true)[1], true, label)
    end
end

--------------------------------------------------------------------------------
-- Panes
--------------------------------------------------------------------------------
-- A settings window with tiles; pressing one replaces the content with panes[title].
local function tile_window(panes)
    local tiles, win = {}, nil
    for _, title in ipairs({ "General", "Fonts" }) do
        if panes[title] then
            local tile = el({ AXRole = "AXButton" }, { text(title) })
            tile.on_press = function()
                set_children(win, panes[title])
                return true
            end
            table.insert(tiles, tile)
            tiles[title] = tile
        end
    end
    local header = { text("Personal Settings") }
    win = window({ group(table.move(tiles, 1, #tiles, 2, header)) })
    return win, tiles, function()
        set_children(win, { group(header) })
    end
end

function tests.general_pane_is_opened_first_in_new_outlook()
    local larger = button("Larger")
    local win, tiles = tile_window({
        General = { group({ text("Text display size"), button("Smaller"), larger }) },
        Fonts = {},
    })
    local w = world({ menus = { ["Settings…"] = win } })
    eq(change(w, true)[1], true)
    eq(calls(tiles.General), "action:AXPress")
    eq(calls(tiles.Fonts), "")
    eq(calls(larger), "action:AXPress")
end

function tests.fonts_pane_is_opened_for_legacy()
    local s = slider(0)
    local win, tiles = tile_window({ General = {}, Fonts = { group({ s }) } })
    local w = world({ menus = { ["Preferences…"] = win } })
    eq(change(w, true)[1], true)
    eq(calls(tiles.General), "")
    eq(calls(s), "set:AXValue=1")
end

function tests.legacy_under_the_settings_menu_finds_the_other_pane_once()
    local s = slider(0)
    local win, tiles, reset = tile_window({ General = { slider(5, 9) }, Fonts = { group({ s }) } })
    local w = world({ menus = { ["Settings…"] = win } })
    win.close.on_press = function()
        reset()
        w.close(win)
        return true
    end
    local results, of = change(w, true)
    eq(results[1], true)
    eq(calls(s), "set:AXValue=1")
    eq(calls(tiles.General), "action:AXPress", "General tried once")
    -- The pane is remembered, so the next change goes straight to it.
    eq(change(w, true, of)[1], true)
    eq(calls(tiles.General), "action:AXPress")
    eq(calls(s), "set:AXValue=1,set:AXValue=2")
end

function tests.only_real_tiles_are_pressed()
    local checkbox = el({ AXRole = "AXCheckBox", AXTitle = "General" })
    local longer = button("General notifications")
    local win = window({ group({ button("Back"), text("Personal Settings"), checkbox, longer }) })
    local w = world({ menus = { ["Settings…"] = win } })
    eq(change(w, true)[1], false)
    eq(calls(checkbox) .. calls(longer), "")
end

function tests.missing_size_control_ends_after_trying_both_panes()
    local win, tiles, reset = tile_window({ General = {}, Fonts = {} })
    local w = world({ menus = { ["Settings…"] = win } })
    win.close.on_press = function()
        reset()
        w.close(win)
        return true
    end
    eq(change(w, true)[1], false)
    eq(calls(tiles.General) .. "|" .. calls(tiles.Fonts), "action:AXPress|action:AXPress")
    eq(#w.notes, 1, "notifications")
    has(w.note_text(), "Text size not changed")
end

function tests.unlabelled_tile_before_the_header_is_used_but_a_labelled_one_is_not()
    for _, case in ipairs({ { title = nil, pressed = true }, { title = "Back", pressed = false } }) do
        local larger, win = button("Larger"), nil
        local tile = button(case.title)
        tile.on_press = function()
            set_children(win, { group({ text("Text display size"), button("Smaller"), larger }) })
            return true
        end
        win = window({ group({ tile, text("Personal Settings") }) })
        local w = world({ menus = { ["Settings…"] = win } })
        eq(change(w, true)[1], case.pressed, "result")
        eq(calls(tile) ~= "", case.pressed, "pressed")
    end
end

--------------------------------------------------------------------------------
-- Legacy Outlook: slider
--------------------------------------------------------------------------------
function tests.slider_moves_one_step_each_way()
    local w, s = legacy(1)
    local results, of = change(w, true)
    eq(results[1], true)
    eq(calls(s), "set:AXValue=2")
    has(last_overlay(w), "Larger | Step 3 of 3")
    change(w, false, of)
    eq(calls(s), "set:AXValue=2,set:AXValue=1")
    has(last_overlay(w), "Smaller | Step 2 of 3")
end

function tests.slider_is_found_under_either_menu_name()
    local s = slider(0)
    local w = world({ menus = { ["Settings…"] = window({ s }) } })
    eq(change(w, true)[1], true)
    eq(calls(s), "set:AXValue=1")
end

function tests.slider_limits_are_reported_and_flip_the_toggle()
    local w, s = legacy(2)
    local results = {}
    local of = w.load()
    local function toggle()
        eq(
            of.toggleTextSize(function(ok)
                table.insert(results, ok)
            end),
            true
        )
        w.run()
    end
    toggle()
    eq(results[1], false)
    eq(calls(s), "")
    has(last_overlay(w), "Largest size | Step 3 of 3")
    toggle()
    toggle()
    w.restore_print()
    eq(calls(s), "set:AXValue=1,set:AXValue=2", "toggle alternates")

    local at_min = legacy(0)
    change(at_min, false)
    has(last_overlay(at_min), "Smallest size | Step 1 of 3")
end

function tests.failed_slider_change_is_not_retried()
    local w, s = legacy(1)
    s.on_set = function()
        return nil, "error"
    end
    eq(change(w, true)[1], false)
    eq(calls(s), "set:AXValue=2")
    has(w.note_text(), "Check the text size")
end

function tests.a_slider_that_does_not_move_is_not_a_success()
    local w, s = legacy(1)
    s.on_set = function()
        return true -- hs.axuielement reports no error for an element that ignores the change
    end
    eq(change(w, true)[1], false)
    eq(calls(s), "set:AXValue=2")
    has(w.note_text(), "Check the text size")
end

function tests.a_slider_that_moves_late_is_a_success()
    local w, s = legacy(1)
    s.on_set = function(_, value)
        w.later = w.hs.timer.doAfter(0.5, function()
            s.attrs.AXValue = value
        end)
        return true
    end
    eq(change(w, true)[1], true)
    has(last_overlay(w), "Step 3 of 3")
end

function tests.legacy_slider_with_end_labels_is_found()
    local s = slider(1)
    local win = window({ group({ text("Text display size"), text("Small"), s, text("Large") }) })
    local w = world({ menus = { ["Preferences…"] = win } })
    eq(change(w, true)[1], true)
    eq(calls(s), "set:AXValue=2")
end

function tests.an_error_during_the_change_is_not_retried()
    local w, s = legacy(1)
    s.on_set = function()
        error("connection lost")
    end
    eq(change(w, true)[1], false)
    eq(calls(s), "set:AXValue=2")
    has(w.note_text(), "Check the text size")
end

function tests.only_the_slider_beside_the_label_is_moved()
    local other, s = slider(3, 9), slider(1)
    local win = window({ group({ other }), group({ text("Text display size"), s }) })
    local w = world({ menus = { ["Preferences…"] = win } })
    eq(change(w, true)[1], true)
    eq(calls(s), "set:AXValue=2")
    eq(calls(other), "")
end

function tests.two_sliders_without_a_label_are_left_alone()
    local a, b = slider(1), slider(1)
    local w = world({ menus = { ["Preferences…"] = window({ text("Personal Settings"), a, b }) } })
    eq(change(w, true)[1], false)
    eq(calls(a) .. calls(b), "")
end

--------------------------------------------------------------------------------
-- Finding and closing the right window
--------------------------------------------------------------------------------
local function mail_window(subject)
    local delete = button("Delete")
    local win = window({ text(subject), button("Reply"), delete, el({ AXRole = "AXTextArea" }) }, "Message")
    win.delete = delete
    return win
end

local function untouched(win)
    eq(calls(win.delete) .. calls(win.close) .. calls(win.minimize) .. calls(win.zoom), "", "mail window")
end

function tests.open_mail_windows_are_ignored()
    local mail = mail_window("Text display size")
    local w = world({ windows = { mail }, menus = { ["Settings…"] = true } })
    eq(change(w, true)[1], false)
    untouched(mail)
    eq(#w.keys, 0)
    has(w.note_text(), "Settings didn't open")
end

function tests.a_new_message_is_not_taken_for_settings()
    for _, subject in ipairs({
        "Tip: change the Text display size in Outlook's settings today",
        "Text display size is far too small since the update last week",
    }) do
        local mail = mail_window(subject)
        table.insert(mail.attrs.AXChildren, slider(1))
        local w = world({ menus = { ["Settings…"] = mail } })
        eq(change(w, true)[1], false)
        untouched(mail)
        has(w.note_text(), "Settings not recognized")
    end
end

function tests.a_window_too_large_to_read_is_not_trusted()
    local s, children = slider(1), {}
    children[1] = s
    for i = 2, 2100 do
        children[i] = el({ AXRole = "AXRow" })
    end
    table.insert(children, el({ AXRole = "AXWebArea" }))
    local w = world({ menus = { ["Settings…"] = window(children) } })
    eq(change(w, true)[1], false)
    eq(calls(s), "")
end

function tests.unreadable_window_list_stops_before_anything_opens()
    local mail = mail_window("Text display size")
    local w = world({ windows = { mail }, menus = {} })
    w.fail_window_reads = 100
    eq(change(w, true)[1], false)
    untouched(mail)
    eq(#w.log > 0 and w.log[1]:match("^menu"), nil, "menu used")
    eq(#w.keys, 0)
    has(w.note_text(), "isn't responding")
end

function tests.a_window_that_appears_late_is_waited_for()
    local win = size_window(button("Smaller"), button("Larger"))
    local w = world({ menus = { ["Settings…"] = true } })
    local of = w.load()
    local result
    of.adjustTextSize(true, function(ok)
        result = ok
    end)
    w.run(1)
    eq(result, nil, "still waiting")
    w.windows = { win }
    w.run()
    w.restore_print()
    eq(result, true)
end

function tests.translated_menu_falls_back_to_the_shortcut()
    local larger = button("Larger")
    local w = world({ shortcut = size_window(button("Smaller"), larger) })
    eq(change(w, true)[1], true)
    eq(table.concat(w.keys, " "), "cmd+,")
    eq(calls(larger), "action:AXPress")
end

function tests.cmd_w_is_sent_only_to_a_focused_settings_window()
    local cases = {
        { focused = true, press = nil, keys = "cmd+w" }, -- no close button
        { focused = false, press = nil, keys = "" },
        { focused = true, press = "error", keys = "cmd+w" },
        { focused = false, press = "error", keys = "" },
        { focused = true, press = "unconfirmed", keys = "" }, -- may already be closing
    }
    for i, case in ipairs(cases) do
        local win = size_window(button("Smaller"), button("Larger"))
        local mail = mail_window("Hello")
        local w = world({
            windows = { mail },
            menus = { ["Settings…"] = win },
            focused = case.focused and win or mail,
        })
        if case.press == nil then
            win.attrs.AXCloseButton = nil
        else
            win.close.on_press = function()
                if case.press == "unconfirmed" then
                    return false
                end
                return nil, "error"
            end
        end
        eq(change(w, true)[1], true, "case " .. i)
        eq(table.concat(w.keys, " "), case.keys, "keys in case " .. i)
    end
end

function tests.cyclic_trees_end()
    local win = window({ text("Personal Settings") })
    table.insert(win.attrs.AXChildren, win)
    table.insert(win.attrs.AXChildren, win)
    local reads = 0
    win.on_read = function()
        reads = reads + 1
    end
    local ax = require("outlook_font.ax")
    local nodes = ax.snapshot(win)
    assert(#nodes <= 2000, #nodes)
    assert(reads < 10000, reads)
end

--------------------------------------------------------------------------------
-- Preconditions, retries, busy
--------------------------------------------------------------------------------
function tests.outlook_not_running()
    -- What a search by name would return: a browser window titled "Outlook".
    local w = world({ not_running = true, lookalike = { pid = function() end } })
    local results, of = change(w, true)
    eq(w.started, false)
    eq(#results, 0, "callbacks")
    has(w.note_text(), "Outlook isn't running")
    has(last_overlay(w), "Outlook isn't running")
    change(w, true, of)
    eq(#w.notes, 2, "the next press is accepted")
end

function tests.missing_permission_is_named()
    local w = new_outlook({ no_access = true })
    local results = change(w, true)
    eq(w.started, false)
    eq(#results, 0)
    eq(w.activated, 0)
    eq(#w.keys, 0)
    has(w.note_text(), "Accessibility")
end

function tests.missing_element_does_not_blame_the_permission()
    local w = new_outlook({ no_element = true })
    eq(change(w, true)[1], false)
    has(w.note_text(), "isn't responding")
end

function tests.retries_are_counted_and_reported_once()
    local win = window({ text("Personal Settings") })
    local w = world({ menus = { ["Settings…"] = win } })
    local results = change(w, true)
    eq(#results, 1, "callbacks")
    eq(results[1], false)
    eq(select(2, table.concat(w.log, "\n"):gsub("menu:Settings…", "")), 3, "attempts")
    eq(#w.notes, 1, "notifications")
end

function tests.a_retry_can_succeed()
    local tries = 0
    local larger = button("Larger")
    local win = window({ text("Personal Settings") })
    local w = world({ menus = { ["Settings…"] = win } })
    win.close.on_press = function()
        tries = tries + 1
        w.close(win)
        if tries == 1 then
            set_children(win, { group({ text("Text display size"), button("Smaller"), larger }) })
        end
        return true
    end
    eq(change(w, true)[1], true)
    eq(calls(larger), "action:AXPress")
    eq(#w.notes, 0)
end

function tests.a_window_that_stays_open_does_not_hide_the_real_error()
    local win = window({ text("Personal Settings") })
    local w = world({ menus = { ["Settings…"] = win } })
    win.close.on_press = function()
        return true -- claims success, but the window stays
    end
    eq(change(w, true)[1], false)
    has(w.note_text(), "Text size not changed")
end

function tests.a_failing_notification_does_not_block_later_presses()
    local w, _, larger = new_outlook()
    larger.on_press = function()
        return false
    end
    local of = w.load()
    local new = w.hs.notify.new
    w.hs.notify.new = function()
        error("no notifications")
    end
    eq(change(w, true, of)[1], false)
    w.hs.notify.new = new
    larger.on_press = nil
    eq(change(w, true, of)[1], true)
end

function tests.a_second_press_is_answered_and_changes_nothing()
    local w, _, larger = new_outlook()
    local of = w.load()
    local first, second = 0, 0
    eq(
        of.adjustTextSize(true, function()
            first = first + 1
        end),
        true
    )
    has(last_overlay(w), "Larger… | Changing now")
    eq(
        of.adjustTextSize(true, function()
            second = second + 1
        end),
        false
    )
    has(last_overlay(w), "Still changing")
    w.run()
    w.restore_print()
    eq(first .. "/" .. second, "1/0", "callbacks")
    eq(calls(larger), "action:AXPress")
    has(last_overlay(w), "Larger | Text display size")
end

function tests.an_unexpected_error_does_not_block_later_presses()
    local w = new_outlook()
    local of = w.load()
    local activate = w.app.activate
    w.app.activate = function()
        error("gone")
    end
    eq(pcall(of.adjustTextSize, true), false)
    w.app.activate = activate
    eq(change(w, true, of)[1], true)
end

--------------------------------------------------------------------------------
-- Overlay and notifications
--------------------------------------------------------------------------------
function tests.success_is_confirmed_once()
    local w = new_outlook()
    change(w, true)
    eq(#w.notes, 0, "notifications")
    local last = w.canvases[#w.canvases]
    eq(last.elements.delete, true, "removed after its time")
    has(last.elements.behavior, "fullScreenAuxiliary")
end

function tests.overlay_is_large_centred_and_readable()
    for _, dark in ipairs({ true, false }) do
        local w = new_outlook({ dark = dark, screen = { x = 100, y = 50, w = 1440, h = 900 } })
        change(w, true)
        local elements = w.canvases[#w.canvases].elements
        local background, title, detail = elements[1], elements[2], elements[3]
        local rect = w.canvases[#w.canvases].rect
        eq(rect.x + rect.w / 2, 820, "horizontal centre")
        eq(rect.y + rect.h / 2, 500, "vertical centre")
        eq(background.action, "strokeAndFill")
        assert(background.frame.w > 400 and background.frame.h > 100, "background size")
        eq(title.textSize, 48)
        assert(detail.textSize >= 24, "detail size")
        assert(title.frame.y >= 20 and title.frame.h >= title.textSize, "title frame")
        assert(detail.frame.y + detail.frame.h <= background.frame.h, "detail inside the panel")
        eq(background.fillColor.hex, dark and "#1E1E1E" or "#FFFFFF")
        eq(title.textColor.hex, dark and "#FFFFFF" or "#000000")
    end
end

function tests.overlay_scale_only_for_a_few_whole_steps()
    local cases = { { 1, 2, true }, { 0.5, 2, false }, { 10, 99, false } }
    for _, case in ipairs(cases) do
        local s = slider(case[1], case[2])
        local w = world({ menus = { ["Preferences…"] = window({ s }) } })
        change(w, true)
        eq(last_overlay(w):find("Step", 1, true) ~= nil, case[3], "scale for " .. case[1] .. "/" .. case[2])
    end
end

function tests.long_titles_shrink_to_fit()
    local w = new_outlook({ config = { overlayText = { larger = "Deutlich größere Textanzeige", smaller = "x" } } })
    eq(change(w, true)[1], true, "matching does not depend on overlayText")
    local title = w.canvases[#w.canvases].elements[2]
    assert(title.textSize < 48 and title.textSize >= 20, title.textSize)
end

function tests.a_broken_overlay_does_not_fail_the_change()
    local w = new_outlook({ canvas_error = true })
    eq(change(w, true)[1], true)
    has(table.concat(w.log, "\n"), "the overlay failed")
end

function tests.without_the_overlay_notifications_are_used()
    local w = new_outlook({ config = { showOverlay = false } })
    w.load("init.lua")
    w.bound.g.fn()
    w.run()
    eq(#w.canvases, 1, "only the icon is drawn")
    has(w.note_text(), "Text is larger.")
    eq(w.notes[1].withdrawAfter, 3, "a success does not stay in Notification Center")

    local s = legacy(2, { config = { showOverlay = false } })
    change(s, true)
    has(s.note_text(), "Largest size")
    w.restore_print()
end

function tests.errors_stay_and_are_logged()
    local w = new_outlook({ no_access = true })
    change(w, true)
    eq(w.notes[1].withdrawAfter, 0)
    eq(w.notes[1].autoWithdraw, false)
    has(table.concat(w.log, "\n"), "Permission needed")
end

function tests.every_failure_names_a_next_step()
    for name, reason in pairs(require("outlook_font.outlook").FAIL) do
        assert(#reason.title > 0 and #reason.title <= 26, name .. " title")
        assert(reason.message:match("%.$"), name .. " message")
    end
end

--------------------------------------------------------------------------------
-- Config
--------------------------------------------------------------------------------
local function sanitize(ext)
    local cfg, warnings = require("outlook_font.config").sanitize(ext)
    return cfg, table.concat(warnings, "\n")
end

function tests.config_file_is_applied()
    local w = world({ config = { delays = { timeout = 7 }, hotkeys = { toggle = false } } })
    local of = w.load()
    w.restore_print()
    eq(of.cfg.delays.timeout, 7)
    eq(of.cfg.delays.activate, 0.1, "other keys keep their defaults")
    eq(of.cfg.hotkeys.toggle, false)
    eq(#w.notes, 0)
end

function tests.config_problems_are_reported()
    local cases = {
        { { config_raw = "{ broken" }, "not valid JSON" },
        { { config_raw = "[1]", config = { 1 } }, "must contain one { ... } object" },
        { { config = {}, open_error = "Permission denied" }, "Permission denied" },
        { { config = {}, read_error = "Is a directory" }, "Is a directory" },
        { { config = { showoverlay = false } }, "showoverlay (unknown key)" },
    }
    for _, case in ipairs(cases) do
        local w = world(case[1])
        w.load()
        w.restore_print()
        eq(#w.notes, 1, "notifications for " .. case[2])
        has(w.note_text(), case[2])
    end
    for _, quiet in ipairs({ {}, { config_raw = "// only a comment\n" }, { config = {} } }) do
        local w = world(quiet)
        w.load()
        w.restore_print()
        eq(#w.notes, 0, "notifications")
    end
end

function tests.comments_are_removed_but_not_from_texts()
    local w = world({
        config = {},
        config_raw = '{ // one\n "a": "x // \\" /* y */", /* two\n */ "b": 1 }',
    })
    w.load()
    w.restore_print()
    eq(w.decoded, '{ \n "a": "x // \\" /* y */",  "b": 1 }')
end

function tests.defaults_are_valid()
    local config = require("outlook_font.config")
    local cfg, warnings = sanitize(config.defaults())
    eq(warnings, "")
    eq(cfg.hotkeys.increase.key, "g")
end

function tests.bad_values_are_reset_with_a_warning()
    local nan = 0 / 0
    local cases = {
        { { delays = { activate = -1 } }, "delays.activate" },
        { { delays = { waitInterval = 0 } }, "delays.waitInterval" },
        { { delays = { waitInterval = 4 } }, "delays.waitInterval (less than" },
        { { delays = { timeout = nan } }, "delays.timeout" },
        { { delays = { timeOut = 5 } }, "delays.timeOut (unknown key)" },
        { { delays = "fast" }, "delays (table)" },
        { { delays = { 1 } }, "delays (table)" },
        { { retry = { attempts = 1e9 } }, "retry.attempts" },
        { { retry = { attempts = 1.5 } }, "retry.attempts" },
        { { retry = { interval = "1" } }, "retry.interval" },
        { { overlayDuration = 0 }, "overlayDuration" },
        { { showOverlay = "no" }, "showOverlay" },
        { { labelTexts = { "" } }, "labelTexts" },
        { { labelTexts = {} }, "labelTexts" },
        { { headerLabels = "Settings" }, "headerLabels" },
        { { overlayText = { larger = " " } }, "overlayText.larger" },
    }
    local expected = sanitize({})
    for _, case in ipairs(cases) do
        local cfg, warnings = sanitize(case[1])
        has(warnings, case[2])
        for _, key in ipairs({ "activate", "waitInterval", "timeout" }) do
            eq(cfg.delays[key], expected.delays[key], case[2])
        end
        eq(cfg.retry.attempts, 2)
        eq(cfg.retry.interval, 0.2)
        eq(cfg.overlayDuration, 1.2)
        eq(cfg.showOverlay, true)
        eq(#cfg.labelTexts, #expected.labelTexts)
        eq(#cfg.headerLabels, #expected.headerLabels)
        eq(cfg.overlayText.larger, "Larger")
    end
    local _, warnings = sanitize({ mode = "auto", appNames = { "Outlook" }, hotkeys = {} })
    eq(warnings, "", "keys of older versions")
end

function tests.shortcuts_are_checked()
    local function hotkeys(increase, decrease, toggle)
        local cfg, warnings = sanitize({ hotkeys = { increase = increase, decrease = decrease, toggle = toggle } })
        return cfg.hotkeys, warnings
    end
    -- A misspelled modifier would otherwise bind the bare letter everywhere.
    local result, warnings = hotkeys({ mods = { "crtl" }, key = "g" })
    has(warnings, "hotkeys")
    eq(#result.increase.mods, 3)
    result, warnings = hotkeys({ mods = {}, key = "g" })
    has(warnings, "hotkeys")
    eq(#result.increase.mods, 3)
    -- Function keys may stand alone.
    result, warnings = hotkeys({ mods = {}, key = "f18" }, nil, false)
    eq(warnings, "")
    eq(result.increase.key, "f18")
    eq(result.toggle, false)
    -- The same shortcut twice, written differently.
    result, warnings = hotkeys({ mods = { "cmd", "alt" }, key = "K" }, { mods = { "option", "command" }, key = "k" })
    has(warnings, "different shortcuts")
    eq(result.increase.key .. result.decrease.key, "gk")
    result, warnings = hotkeys(nil, nil, { mods = { "cmd", "ctrl", "alt" }, key = "g" })
    has(warnings, "turned off")
    eq(result.toggle, false)
    result, warnings = hotkeys(nil, nil, { mods = "ctrl", key = "t" })
    has(warnings, "hotkeys.toggle")
    eq(result.toggle.key, "t")
end

function tests.older_overlay_text_still_identifies_buttons()
    local larger = button("Isommaksi")
    local w = world({
        menus = { ["Settings…"] = size_window(button("Pienemmäksi"), larger) },
        config = { overlayText = { larger = "Isommaksi", smaller = "Pienemmäksi" } },
    })
    eq(change(w, true)[1], true)
    eq(calls(larger), "action:AXPress")
end

--------------------------------------------------------------------------------
-- Shortcuts, menubar and init.lua
--------------------------------------------------------------------------------
function tests.shortcut_text_uses_macos_order_and_aliases()
    local shortcut_text = require("outlook_font.config").shortcut_text
    eq(shortcut_text({ mods = { "cmd", "shift", "ctrl" }, key = "g" }), "⌃⇧⌘G")
    eq(shortcut_text({ mods = { "Command", "option" }, key = "up" }), "⌥⌘UP")
    eq(shortcut_text({ mods = { "hyper" }, key = "g" }), nil)
    eq(shortcut_text(nil), nil)
end

function tests.refused_and_invalid_hotkeys_are_reported()
    local w = world({})
    local of = w.load()
    local mods = { "ctrl", "cmd" }
    local active = of.bindHotkeys({
        increase = { mods = mods, key = "taken" },
        decrease = { mods = mods, key = "nonsense" },
        toggle = { mods = mods, key = "t" },
    })
    eq(active.increase, nil)
    eq(active.decrease, nil)
    eq(active.toggle, "⌃⌘T")
    eq(#w.notes, 2, "notifications")
    has(w.note_text(), "may already use it")
    has(w.note_text(), "Invalid key: nonsense")
    of.bindHotkeys({ increase = { mods = mods, key = "x" } })
    has(w.note_text(), "The decrease shortcut needs")
    of.bindHotkeys({ increase = { mods = { "crtl" }, key = "y" } })
    eq(w.bound.y, nil, "misspelled modifier")
    of.bindHotkeys(nil)
    w.restore_print()
    has(w.note_text(), "needs a table")
end

function tests.every_form_hammerspoon_accepts_can_be_bound()
    local w = world({})
    local of = w.load()
    local active = of.bindHotkeys({
        increase = { mods = "cmd-alt", key = "g" },
        decrease = { mods = { "cmd" }, key = 5 },
        toggle = { mods = {}, key = "home" },
    })
    w.restore_print()
    eq(#w.notes, 0, "notifications")
    eq(active.increase, "⌥⌘G")
    eq(active.decrease, "⌘ key 5")
    eq(active.toggle, "HOME")
    assert(w.bound.g and w.bound[5] and w.bound.home, "all bound")
end

function tests.hotkeys_change_in_their_own_direction()
    local w, s = legacy(1)
    local of = w.load()
    local log = {}
    of.bindHotkeys({
        increase = of.cfg.hotkeys.increase,
        decrease = of.cfg.hotkeys.decrease,
        toggle = of.cfg.hotkeys.toggle,
        onComplete = function(ok, direction)
            table.insert(log, direction .. "=" .. tostring(ok))
        end,
    })
    for _, key in ipairs({ "g", "k", "t" }) do
        w.bound[key].fn()
        w.run()
    end
    w.restore_print()
    eq(calls(s), "set:AXValue=2,set:AXValue=1,set:AXValue=2")
    eq(table.concat(log, " "), "increase=true decrease=true toggle=true")
end

local function menu_titles(w)
    local titles = {}
    for _, item in ipairs(w.menubar.setMenu_value()) do
        table.insert(titles, item.title)
    end
    return titles
end

function tests.init_builds_the_menubar_item()
    local w, s = legacy(1)
    w.load("init.lua")
    eq(w.menubar.setIcon_value.is_image, true)
    eq(#w.menubar.setIcon_value.canvas.elements, 3, "shapes in the icon")
    eq(w.menubar.setTitle_value, nil)
    has(w.menubar.setTooltip_value, "Text Size for Outlook")
    local titles = menu_titles(w)
    eq(titles[1], "Text Size for Outlook")
    eq(titles[2], "Larger Text Size  ⌃⌥⌘G")
    eq(titles[3], "Smaller Text Size  ⌃⌥⌘K")
    eq(titles[4], "Toggle Text Size (Next: Larger)  ⌃⌥⌘T")

    local items = w.menubar.setMenu_value()
    items[2].fn()
    w.run()
    eq(calls(s), "set:AXValue=2")
    has(menu_titles(w)[4], "Next: Smaller")
    items[3].fn()
    w.run()
    items[4].fn()
    w.run()
    eq(calls(s), "set:AXValue=2,set:AXValue=1,set:AXValue=2")
    items[6].fn()
    w.restore_print()
    eq(w.reloaded, true)
end

function tests.init_without_icon_or_menubar()
    local w = world({ canvas_error = true, config = { hotkeys = { toggle = false } } })
    w.load("init.lua")
    eq(w.menubar.setTitle_value, "A")
    eq(menu_titles(w)[4], "Toggle Text Size (Next: Larger)", "no shortcut shown when it is off")
    w.restore_print()

    w = world({ no_menubar = true })
    w.load("init.lua")
    w.restore_print()
    has(w.note_text(), "menubar item could not be created")
end

--------------------------------------------------------------------------------
-- Runner
--------------------------------------------------------------------------------
local names = {}
for name in pairs(tests) do
    table.insert(names, name)
end
table.sort(names)

local failed = 0
local real_print = print
for _, name in ipairs(names) do
    -- Every test starts from freshly loaded modules.
    for module in pairs(package.loaded) do
        if module == "outlook-font" or module:match("^outlook_font%.") then
            package.loaded[module] = nil
        end
    end
    local ok, err = xpcall(tests[name], debug.traceback)
    _G.print = real_print -- a failed test may have left the fake one in place
    if ok then
        print("ok " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name .. ": " .. tostring(err))
    end
end
print(string.format("%d tests, %d failed", #names, failed))
os.exit(#names > 0 and failed == 0 and 0 or 1)
