-- Fake Hammerspoon and Outlook for the tests. It follows the documented behaviour of the
-- real modules where that matters:
--   * timers are queued; a doAfter timer nobody references is garbage-collected and never fires
--   * every accessibility read returns a new object, equal to earlier ones only through ==
--   * selectMenuItem and hotkey.bind return nil on failure, json.decode returns nil on bad input
--   * canvas elements reject unknown attributes, and numeric frame values are points
local M = {}

local CANVAS_ATTRIBUTES = {}
for name in
    ([[type action frame center radius fillColor strokeColor strokeWidth roundedRectRadii text textColor
       textSize textFont textAlignment textLineBreak coordinates closed strokeCapStyle strokeJoinStyle
       antialias id padding]]):gmatch("%S+")
do
    CANVAS_ATTRIBUTES[name] = true
end

--------------------------------------------------------------------------------
-- Accessibility elements
--------------------------------------------------------------------------------
local proxy_mt = {
    __index = function(p, key)
        return rawget(p, "target")[key]
    end,
    __eq = function(a, b)
        return rawget(a, "target") == rawget(b, "target")
    end,
}

local function wrap(value)
    if type(value) ~= "table" then
        return value
    end
    if value.is_element then
        return setmetatable({ target = value }, proxy_mt)
    end
    local out = {}
    for i, v in ipairs(value) do
        out[i] = wrap(v)
    end
    return out
end

-- attrs.AXChildren is filled from `children`. `calls` records "action:name" and "set:name=value".
-- on_press / on_set replace the result; without them a press succeeds and a set stores the value.
function M.el(attrs, children)
    local e = { is_element = true, attrs = attrs, calls = {} }
    attrs.AXChildren = children or {}
    for _, child in ipairs(attrs.AXChildren) do
        child.attrs.AXParent = e
    end
    function e.attributeValue(_, name)
        if e.on_read then
            e.on_read(name)
        end
        return wrap(attrs[name])
    end
    function e.performAction(_, name)
        table.insert(e.calls, "action:" .. name)
        if name ~= "AXPress" then
            return nil, "unsupported action"
        end
        if e.on_press then
            return e.on_press()
        end
        return wrap(e)
    end
    function e.setAttributeValue(_, name, value)
        table.insert(e.calls, "set:" .. name .. "=" .. tostring(value))
        if e.on_set then
            return e.on_set(name, value)
        end
        if attrs[name] == nil then
            return nil, "unsupported attribute"
        end
        attrs[name] = value
        return wrap(e)
    end
    return e
end

function M.set_children(element, children)
    element.attrs.AXChildren = children
    for _, child in ipairs(children) do
        child.attrs.AXParent = element
    end
end

--------------------------------------------------------------------------------
-- Hammerspoon
--------------------------------------------------------------------------------
-- opts:
--   menus        = { ["Settings…"] = window } menu items that exist and what they open
--   shortcut     = window opened by cmd+,
--   windows      = windows that are already open
--   focused      = Outlook's focused window (default: the window opened last)
--   not_running, no_access, no_element, no_interface_style = true
--   config       = decoded content of outlook-font.json, or config_raw = its text
function M.new(opts)
    local w = { now = 0, keys = {}, log = {}, notes = {}, canvases = {}, bound = {}, activated = 0 }
    local waiting = {} -- waitUntil timers keep themselves alive
    local delayed = setmetatable({}, { __mode = "v" }) -- doAfter timers do not
    local sequence = 0

    w.windows = opts.windows or {}
    local axapp = M.el({ AXRole = "AXApplication" })
    w.axapp = axapp
    axapp.attributeValue = function(_, name)
        if name == "AXWindows" then
            if w.fail_window_reads and w.fail_window_reads > 0 then
                w.fail_window_reads = w.fail_window_reads - 1
                return nil, "cannot complete"
            end
            return wrap(w.windows)
        elseif name == "AXFocusedWindow" then
            return wrap(opts.focused or w.windows[#w.windows])
        end
    end

    local function open(window)
        if type(window) == "table" and window.is_element then
            window.on_closed = false
            local all = {}
            for _, open_window in ipairs(w.windows) do
                if open_window ~= window then
                    table.insert(all, open_window)
                end
            end
            table.insert(all, window)
            w.windows = all
        end
    end

    function w.close(window)
        local all = {}
        for _, open_window in ipairs(w.windows) do
            if open_window ~= window then
                table.insert(all, open_window)
            end
        end
        w.windows = all
    end

    w.app = {
        pid = function()
            return 1
        end,
        activate = function()
            w.activated = w.activated + 1
        end,
        selectMenuItem = function(_, path)
            table.insert(w.log, "menu:" .. path[#path])
            local window = (opts.menus or {})[path[#path]]
            if window == nil then
                return nil
            end
            open(window)
            return true
        end,
    }

    local function new_timer(list, delay, fn)
        sequence = sequence + 1
        local timer = { due = w.now + delay, fn = fn, order = sequence }
        function timer.stop()
            timer.stopped = true
            return timer
        end
        list[sequence] = timer
        return timer
    end

    -- Runs timers in order until none is left, or until `limit` seconds have passed.
    function w.run(limit)
        local stop_at = limit and (w.now + limit) or math.huge
        for _ = 1, 20000 do
            collectgarbage()
            local next_timer, from
            for _, list in ipairs({ waiting, delayed }) do
                for _, timer in pairs(list) do
                    if
                        not timer.stopped
                        and (
                            next_timer == nil
                            or timer.due < next_timer.due
                            or (timer.due == next_timer.due and timer.order < next_timer.order)
                        )
                    then
                        next_timer, from = timer, list
                    end
                end
            end
            if next_timer == nil or next_timer.due > stop_at then
                w.now = limit and stop_at or w.now
                return
            end
            w.now = math.max(w.now, next_timer.due)
            if next_timer.interval then
                next_timer.due = w.now + next_timer.interval
            else
                from[next_timer.order] = nil
            end
            next_timer.fn(next_timer)
        end
        error("the timers never finished", 0)
    end

    local hs = { configdir = "/fake/hs" }
    w.hs = hs
    hs.accessibilityState = function()
        return not opts.no_access
    end
    hs.application = {
        applicationsForBundleID = function(id)
            assert(id == "com.microsoft.Outlook", id)
            return opts.not_running and {} or { w.app }
        end,
        get = function(hint)
            if hint == "com.microsoft.Outlook" and not opts.not_running then
                return w.app
            end
            return opts.lookalike
        end,
        find = function()
            return opts.lookalike
        end,
    }
    hs.axuielement = {
        applicationElement = function()
            return not opts.no_element and axapp or nil
        end,
    }
    hs.eventtap = {
        keyStroke = function(mods, key, _, target)
            assert(target == w.app, "keys must be sent to Outlook only")
            table.insert(w.keys, table.concat(mods, "+") .. "+" .. key)
            if key == "," then
                open(opts.shortcut)
            end
        end,
    }
    hs.hotkey = {
        bind = function(mods, key, fn)
            if key == "nonsense" then
                error("Invalid key: " .. key)
            end
            if key == "taken" then
                return nil
            end
            w.bound[key] = { mods = mods, fn = fn }
            return w.bound[key]
        end,
    }
    hs.json = {
        decode = function(raw)
            w.decoded = raw
            return opts.config
        end,
    }
    hs.notify = {
        new = function(note)
            return {
                send = function()
                    table.insert(w.notes, note)
                end,
            }
        end,
    }
    hs.host = {
        interfaceStyle = function()
            return opts.dark and "Dark" or nil
        end,
    }
    hs.screen = {
        mainScreen = function()
            local frame = opts.screen or { x = 0, y = 0, w = 1440, h = 900 }
            return {
                fullFrame = function()
                    return frame
                end,
                frame = function()
                    return frame
                end,
            }
        end,
    }
    hs.canvas = {
        new = function(frame)
            if opts.canvas_error then
                error("canvas failed")
            end
            local methods = {}
            local canvas = setmetatable({ rect = frame, elements = {} }, {
                __index = methods,
                __newindex = function(c, index, element)
                    assert(type(index) == "number", "unknown canvas field " .. tostring(index))
                    for name in pairs(element) do
                        assert(CANVAS_ATTRIBUTES[name], "not a canvas attribute: " .. name)
                    end
                    c.elements[index] = element
                end,
            })
            for _, name in ipairs({ "show", "hide", "delete" }) do
                methods[name] = function(c)
                    c.elements[name] = true
                    return c
                end
            end
            function methods.frame(c, rect)
                rawset(c, "rect", rect)
                return c
            end
            function methods.behaviorAsLabels(c, labels)
                c.elements.behavior = table.concat(labels, ",")
                return c
            end
            function methods.minimumTextSize(c, index, text)
                local size = c.elements[index].textSize
                return { w = utf8.len(text) * size * 0.6, h = size * 1.2 }
            end
            function methods.imageFromCanvas(c)
                return { is_image = true, canvas = c }
            end
            table.insert(w.canvases, canvas)
            return canvas
        end,
    }
    hs.menubar = {
        new = function()
            if opts.no_menubar then
                return nil
            end
            local item = {}
            for _, name in ipairs({ "setTitle", "setTooltip", "setMenu", "setIcon" }) do
                item[name] = function(_, value)
                    item[name .. "_value"] = value
                    return item
                end
            end
            w.menubar = item
            return item
        end,
    }
    hs.reload = function()
        w.reloaded = true
    end
    hs.timer = {
        secondsSinceEpoch = function()
            return w.now
        end,
        doAfter = function(delay, fn)
            return new_timer(delayed, delay, fn)
        end,
        waitUntil = function(predicate, action, interval)
            local timer
            timer = new_timer(waiting, interval, function()
                if predicate() then
                    timer.stop()
                    action(timer)
                end
            end)
            timer.interval = interval
            return timer
        end,
    }

    -- Text of every overlay shown so far, one string per overlay.
    function w.overlays()
        local out = {}
        for _, canvas in ipairs(w.canvases) do
            if canvas.elements.show then
                local parts = {}
                for _, element in ipairs(canvas.elements) do
                    if element.type == "text" then
                        table.insert(parts, element.text)
                    end
                end
                table.insert(out, table.concat(parts, " | "))
            end
        end
        return out
    end

    function w.note_text()
        local out = {}
        for _, note in ipairs(w.notes) do
            table.insert(out, note.title .. ": " .. note.informativeText)
        end
        return table.concat(out, "\n")
    end

    -- Loads a fresh copy of the module (or of init.lua) against this world.
    function w.load(file)
        _G.hs = hs
        for name in pairs(package.loaded) do
            if name == "outlook-font" or name:match("^outlook_font%.") then
                package.loaded[name] = nil
            end
        end
        local real_open, real_print = io.open, print
        -- luacheck: push ignore 122
        io.open = function(path)
            assert(path == "/fake/hs/outlook-font.json", path)
            if opts.open_error then
                return nil, path .. ": " .. opts.open_error, 13
            end
            if opts.config == nil and opts.config_raw == nil then
                return nil, path .. ": No such file or directory", 2
            end
            return {
                read = function()
                    if opts.read_error then
                        return nil, opts.read_error
                    end
                    return opts.config_raw or "{ }"
                end,
                close = function() end,
            }
        end
        _G.print = function(...)
            table.insert(w.log, "print:" .. table.concat({ ... }, " "))
        end
        local ok, result = pcall(function()
            if file then
                return dofile(file)
            end
            local of = require("outlook-font")
            of.loadConfig()
            return of
        end)
        io.open = real_open
        -- luacheck: pop
        w.restore_print = function()
            _G.print = real_print
        end
        if not ok then
            w.restore_print()
            error(result, 0)
        end
        return result or package.loaded["outlook-font"]
    end

    return w
end

return M
