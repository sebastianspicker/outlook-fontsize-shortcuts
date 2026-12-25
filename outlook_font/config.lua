-- Configuration concern: defaults, sanitizing and loading of the external JSON(C) file.
-- Self-contained: requires nothing and never notifies; it returns data and problems.
local M = {}

-- True only for contiguous integer keys 1..n; tables with holes are not arrays.
local function is_array(t)
    if type(t) ~= "table" then
        return false
    end
    local count = 0
    for k, _ in pairs(t) do
        if type(k) ~= "number" then
            return false
        end
        count = count + 1
    end
    return count == #t
end

local function deep_copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = deep_copy(v)
    end
    return out
end

local function deep_merge(dst, src)
    if type(dst) ~= "table" then
        dst = {}
    end
    if type(src) ~= "table" then
        return dst
    end

    for k, v in pairs(src) do
        -- An empty table counts as an empty JSON object: merging it is a no-op, whereas
        -- replacing a default object with it would drop all of that object's fields.
        if
            type(v) == "table"
            and type(dst[k]) == "table"
            and (next(v) == nil or not is_array(v))
            and (not is_array(dst[k]))
        then
            dst[k] = deep_merge(dst[k], v)
        else
            dst[k] = deep_copy(v)
        end
    end
    return dst
end

local function strip_jsonc(raw)
    if type(raw) ~= "string" then
        return raw
    end

    local out = {}
    local i = 1
    local len = #raw

    local in_string = false
    local escape = false

    local in_line_comment = false
    local in_block_comment = false

    while i <= len do
        local ch = raw:sub(i, i)
        local next_ch = (i < len) and raw:sub(i + 1, i + 1) or ""

        if in_line_comment then
            -- Line comment ends at newline (handle both \n and \r\n)
            if ch == "\n" then
                in_line_comment = false
                table.insert(out, ch)
            elseif ch == "\r" and next_ch == "\n" then
                in_line_comment = false
                table.insert(out, ch)
                -- \n will be handled in next iteration
            end
            i = i + 1
        elseif in_block_comment then
            if ch == "*" and next_ch == "/" then
                in_block_comment = false
                i = i + 2
            else
                i = i + 1
            end
        elseif in_string then
            table.insert(out, ch)
            if escape then
                -- After an escape, the next character is literal
                -- This handles \", \\, \/, \b, \f, \n, \r, \t, \uXXXX
                escape = false
            elseif ch == "\\" then
                escape = true
            elseif ch == '"' then
                in_string = false
            end
            i = i + 1
        else
            -- Not in string or comment
            if ch == '"' then
                in_string = true
                table.insert(out, ch)
                i = i + 1
            elseif ch == "/" and next_ch == "/" then
                in_line_comment = true
                i = i + 2
            elseif ch == "/" and next_ch == "*" then
                in_block_comment = true
                i = i + 2
            else
                table.insert(out, ch)
                i = i + 1
            end
        end
    end

    -- Note: We don't warn about unterminated strings/comments here
    -- The JSON decoder will report parse errors if the result is invalid
    return table.concat(out)
end

local default_cfg = {
    settingsMenu = { "Outlook", "Settings…" },
    preferencesMenu = { "Outlook", "Preferences…" },
    headerLabels = {
        "Personal Settings",
        "Persönliche Einstellungen",
        "Paramètres personnels",
        "Configuración personal",
    },
    generalLabels = {
        "General", -- also Spanish
        "Allgemein",
        "Général",
    },
    fontsLabels = {
        "Fonts",
        "Schriftarten",
        "Polices",
        "Fuentes",
    },
    labelTexts = {
        "Text display size",
        "Größe der Textanzeige",
        "Textanzeigegröße",
        "Taille d'affichage du texte",
        "Tamaño de visualización de texto",
    },
    -- Words that identify the size buttons. The translations are unconfirmed; one that Outlook
    -- doesn't use has no effect.
    largerLabels = {
        "Larger",
        "Increase",
        "+",
        "Größer",
        "Vergrößern",
        "Plus grand",
        "Agrandir",
        "Augmenter",
        "Más grande",
        "Aumentar",
    },
    smallerLabels = {
        "Smaller",
        "Decrease",
        "-",
        "−",
        "Kleiner",
        "Verkleinern",
        "Plus petit",
        "Réduire",
        "Diminuer",
        "Más pequeño",
        "Reducir",
        "Disminuir",
    },
    overlayText = {
        larger = "Larger",
        smaller = "Smaller",
    },
    delays = {
        activate = 0.1, -- seconds after app:activate()
        waitInterval = 0.05, -- polling interval
        timeout = 3, -- seconds overall timeout for waits
    },
    retry = {
        attempts = 2, -- number of retries after first attempt
        interval = 0.2, -- seconds between retries
    },
    overlayDuration = 1.2, -- seconds before overlay auto-dismisses
    showOverlay = true, -- if false, only notifications are shown (no canvas)
    hotkeys = {
        increase = { mods = { "ctrl", "alt", "cmd" }, key = "g" },
        decrease = { mods = { "ctrl", "alt", "cmd" }, key = "k" },
        toggle = { mods = { "ctrl", "alt", "cmd" }, key = "t" },
    },
}

-- Keys of older versions. They have no effect and are not worth a warning.
local obsolete = { appNames = true, mode = true }

-- Accepted range of every number: { min, max, whole = true | nil }.
local ranges = {
    ["delays.activate"] = { 0, 10 },
    ["delays.waitInterval"] = { 0.01, 5 },
    ["delays.timeout"] = { 0.1, 60 },
    ["retry.attempts"] = { 0, 10, whole = true },
    ["retry.interval"] = { 0, 10 },
    ["overlayDuration"] = { 0.1, 30 },
}

-- Names Hammerspoon accepts for modifiers. It silently drops any other name.
local modifier_names = {
    cmd = "cmd",
    command = "cmd",
    ["⌘"] = "cmd",
    ctrl = "ctrl",
    control = "ctrl",
    ["⌃"] = "ctrl",
    alt = "alt",
    option = "alt",
    ["⌥"] = "alt",
    shift = "shift",
    ["⇧"] = "shift",
}
local modifier_symbols = { { "ctrl", "⌃" }, { "alt", "⌥" }, { "shift", "⇧" }, { "cmd", "⌘" } }

local function is_text(value)
    return type(value) == "string" and value:find("%S") ~= nil
end

local function is_string_array(value)
    if not is_array(value) or #value == 0 then
        return false
    end
    for _, v in ipairs(value) do
        if not is_text(v) then
            return false
        end
    end
    return true
end

-- Finds modifier names inside a text such as "cmd-alt", as Hammerspoon does.
local function split_modifiers(text)
    local found = {}
    for name in pairs(modifier_names) do
        if text:lower():find(name, 1, true) then
            table.insert(found, name)
        end
    end
    return found
end

-- Returns a binding as text in macOS order, for example "⌃⌥⌘G", or nil if it is not valid.
-- Equal shortcuts give equal text. Only function keys may go without a modifier.
-- With `from_lua` (a binding written in init.lua) everything Hammerspoon accepts is valid: mods as
-- one text, key codes, and any key without modifiers. Unknown modifier names never are.
function M.shortcut_text(binding, from_lua)
    if type(binding) ~= "table" then
        return nil
    end
    local key, mods = binding.key, binding.mods
    if from_lua and type(key) == "number" then
        key = " key " .. key
    end
    if from_lua and type(mods) == "string" then
        local found = split_modifiers(mods)
        mods = (#found > 0 or not is_text(mods)) and found or nil
    end
    if not is_text(key) or not is_array(mods) then
        return nil
    end
    local used = {}
    for _, name in ipairs(mods) do
        local modifier = type(name) == "string" and modifier_names[name:lower()]
        if not modifier then
            return nil
        end
        used[modifier] = true
    end
    if next(used) == nil and not from_lua and not key:lower():match("^f%d%d?$") then
        return nil
    end
    local text = ""
    for _, pair in ipairs(modifier_symbols) do
        text = text .. (used[pair[1]] and pair[2] or "")
    end
    return text .. (type(binding.key) == "number" and key or key:upper())
end

local function sanitize_config(ext)
    local warnings = {}
    local function warn(key, expected)
        table.insert(warnings, key .. " (" .. expected .. ")")
    end

    if type(ext) ~= "table" then
        return deep_copy(default_cfg), warnings
    end

    -- Unknown keys, at the top level and inside the tables of the defaults.
    for key, value in pairs(ext) do
        local default = default_cfg[key]
        if default == nil then
            if not obsolete[key] then
                warn(tostring(key), "unknown key")
            end
        elseif type(value) == "table" and type(default) == "table" and not (is_array(default) or is_array(value)) then
            for subkey in pairs(value) do
                if default[subkey] == nil then
                    warn(key .. "." .. tostring(subkey), "unknown key")
                end
            end
        end
    end

    local merged = deep_merge(deep_copy(default_cfg), ext)

    for key, default in pairs(default_cfg) do
        local value = merged[key]
        if is_array(default) then
            if not is_string_array(value) then
                warn(key, "list of texts")
                merged[key] = deep_copy(default)
            end
        elseif type(default) == "table" and (type(value) ~= "table" or is_array(value)) then
            warn(key, "table")
            merged[key] = deep_copy(default)
        end
    end

    for _, key in ipairs({ "larger", "smaller" }) do
        if not is_text(merged.overlayText[key]) then
            warn("overlayText." .. key, "text")
            merged.overlayText[key] = default_cfg.overlayText[key]
        end
    end

    for path, range in pairs(ranges) do
        local group, key = path:match("^(%w+)%.(%w+)$")
        local values = group and merged[group] or merged
        local defaults = group and default_cfg[group] or default_cfg
        key = key or path
        local value = values[key]
        local valid = type(value) == "number" and value >= range[1] and value <= range[2]
        if not valid or (range.whole and value % 1 ~= 0) then
            warn(path, string.format("%snumber from %g to %g", range.whole and "whole " or "", range[1], range[2]))
            values[key] = defaults[key]
        end
    end
    if merged.delays.waitInterval >= merged.delays.timeout then
        warn("delays.waitInterval", "less than delays.timeout")
        merged.delays.waitInterval = default_cfg.delays.waitInterval
        merged.delays.timeout = default_cfg.delays.timeout
    end

    if type(merged.showOverlay) ~= "boolean" then
        warn("showOverlay", "true or false")
        merged.showOverlay = default_cfg.showOverlay
    end

    local hotkeys = merged.hotkeys
    local increase, decrease = M.shortcut_text(hotkeys.increase), M.shortcut_text(hotkeys.decrease)
    if not increase or not decrease or increase == decrease then
        warn("hotkeys", "increase and decrease need different shortcuts with known mods and a key")
        hotkeys.increase = deep_copy(default_cfg.hotkeys.increase)
        hotkeys.decrease = deep_copy(default_cfg.hotkeys.decrease)
        increase, decrease = M.shortcut_text(hotkeys.increase), M.shortcut_text(hotkeys.decrease)
    end
    if hotkeys.toggle ~= false and not M.shortcut_text(hotkeys.toggle) then
        warn("hotkeys.toggle", "{ mods, key } or false")
        hotkeys.toggle = deep_copy(default_cfg.hotkeys.toggle)
    end
    local toggle = hotkeys.toggle and M.shortcut_text(hotkeys.toggle)
    if toggle and (toggle == increase or toggle == decrease) then
        warn("hotkeys.toggle", "same shortcut as another action, turned off")
        hotkeys.toggle = false
    end

    table.sort(warnings)
    return merged, warnings
end

function M.defaults()
    return deep_copy(default_cfg)
end

M.sanitize = sanitize_config

-- opts = { path = string, decode = function(raw) -> value } where decode may raise or return nil
-- for invalid JSON (Hammerspoon's decoder returns nil and logs the reason to its console).
-- Returns cfg_or_nil, problems where problems is a list of messages.
function M.load(opts)
    local file, open_error, code = io.open(opts.path, "r")
    if not file then
        -- 2 = ENOENT: the file is optional.
        if code == 2 then
            return nil, {}
        end
        return nil, { "Can't open " .. tostring(open_error) }
    end
    local raw, read_error = file:read("*a")
    file:close()
    if raw == nil then
        return nil, { string.format("Can't read %s: %s", opts.path, tostring(read_error)) }
    end

    local stripped = strip_jsonc(raw)
    if not stripped:find("%S") then
        return nil, {}
    end
    local ok, value = pcall(opts.decode, stripped)
    if not ok or value == nil then
        local reason = ok and "see the Hammerspoon Console" or tostring(value)
        return nil, { string.format("%s is not valid JSON, so the defaults are used (%s).", opts.path, reason) }
    end
    if type(value) ~= "table" or (is_array(value) and next(value) ~= nil) then
        return nil, { string.format("%s must contain one { ... } object, so the defaults are used.", opts.path) }
    end

    local cfg, warnings = sanitize_config(value)
    if #warnings > 0 then
        return cfg, { "Ignored in outlook-font.json: " .. table.concat(warnings, "; ") .. "." }
    end
    return cfg, {}
end

return M
