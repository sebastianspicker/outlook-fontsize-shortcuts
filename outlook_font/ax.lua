-- Accessibility concern: reads a window once into a plain list and answers questions about it.
-- Nothing here presses or changes anything.
local M = {}

-- Bounds for one snapshot. Outlook's settings have a few hundred elements; the limits only
-- stop a huge or cyclic tree from blocking Hammerspoon.
local MAX_DEPTH = 60
local MAX_NODES = 2000

-- A label may be followed by this many bytes ("Text display size:"), but not by a whole sentence.
local MAX_LABEL_SUFFIX = 40

-- Roles a settings tile can have. Checkboxes and the like would change a setting when pressed.
local TILE_ROLES = {
    AXButton = true,
    AXStaticText = true,
    AXImage = true,
    AXGroup = true,
    AXCell = true,
    AXRow = true,
}

local TITLE_BAR_SUBROLES = {
    AXCloseButton = true,
    AXMinimizeButton = true,
    AXZoomButton = true,
    AXFullScreenButton = true,
    AXToolbarButton = true,
}

local function attribute(element, name)
    local ok, value = pcall(function()
        return element:attributeValue(name)
    end)
    if ok then
        return value
    end
    return nil
end

local function normalize(text)
    return (text:gsub("\u{2019}", "'"):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Returns the elements of `root` in depth-first order as nodes
-- { element, role, parent = node, index, last = index of its last descendant }.
-- `truncated` is set on the list if the window was too large to read completely.
function M.snapshot(root)
    local nodes = {}
    local function visit(element, parent, depth)
        if #nodes >= MAX_NODES or depth > MAX_DEPTH then
            nodes.truncated = true
            return
        end
        local node = { element = element, role = attribute(element, "AXRole"), parent = parent, index = #nodes + 1 }
        nodes[node.index] = node
        local children = attribute(element, "AXChildren")
        for _, child in ipairs(type(children) == "table" and children or {}) do
            visit(child, node, depth + 1)
        end
        node.last = #nodes
    end
    if root then
        visit(root, nil, 1)
    end
    return nodes
end

-- The non-blank title, description and value of a node.
local function texts(node)
    if not node.texts then
        node.texts = {}
        for _, name in ipairs({ "AXTitle", "AXDescription", "AXValue" }) do
            local value = attribute(node.element, name)
            if type(value) == "string" and normalize(value) ~= "" then
                table.insert(node.texts, normalize(value))
            end
        end
    end
    return node.texts
end

-- True if a text of the node starts with a label; with `whole`, if it is the label.
local function has_label(node, labels, whole)
    for _, text in ipairs(texts(node)) do
        for _, label in ipairs(labels) do
            label = normalize(label)
            local suffix = #text - #label
            if text:sub(1, #label) == label and suffix <= (whole and 0 or MAX_LABEL_SUFFIX) then
                return true
            end
        end
    end
    return false
end

-- Short words such as "+" must be the whole text; longer ones may be part of it.
local function has_word(node, words)
    for _, text in ipairs(texts(node)) do
        for _, word in ipairs(words) do
            if text == word or (#word > 3 and text:lower():find(word:lower(), 1, true)) then
                return true
            end
        end
    end
    return false
end

local function within(nodes, ancestor, role)
    local found = {}
    for i = ancestor.index, ancestor.last do
        local node = nodes[i]
        if node.role == role and not TITLE_BAR_SUBROLES[attribute(node.element, "AXSubrole") or ""] then
            table.insert(found, node)
        end
    end
    return found
end

function M.count(nodes, role)
    return nodes[1] and #within(nodes, nodes[1], role) or 0
end

-- Static texts that start with one of `labels`.
function M.labels(nodes, labels)
    local found = {}
    for _, node in ipairs(nodes) do
        if node.role == "AXStaticText" and has_label(node, labels) then
            table.insert(found, node)
        end
    end
    return found
end

-- Elements that open the settings pane named by one of `labels`: the enclosing button if there is
-- one, otherwise the labelled element itself. Buttons come first.
function M.tiles(nodes, labels)
    local buttons, others = {}, {}
    for _, node in ipairs(nodes) do
        if TILE_ROLES[node.role] and has_label(node, labels, true) then
            local button = node
            while button and button.role ~= "AXButton" do
                button = button.parent
            end
            table.insert(button and buttons or others, button or node)
        end
    end
    return table.move(others, 1, #others, #buttons + 1, buttons)
end

-- The element right before a settings header, if it has no text that says it is something else.
-- Outlook's General tile sits there and may carry no label of its own.
function M.unlabelled_before(nodes, header_labels)
    for _, header in ipairs(M.labels(nodes, header_labels)) do
        local previous
        for i = 1, header.index - 1 do
            if nodes[i].parent == header.parent then
                previous = nodes[i]
            end
        end
        if previous and not TITLE_BAR_SUBROLES[attribute(previous.element, "AXSubrole") or ""] then
            local silent = true
            for i = previous.index, previous.last do
                silent = silent and #texts(nodes[i]) == 0
            end
            if silent then
                return previous
            end
        end
    end
    return nil
end

-- Keeps the controls that belong to `label`: no other text stands between the two.
local function beside(nodes, label, controls)
    local found = {}
    for _, control in ipairs(controls) do
        local first, last = label.index + 1, control.index - 1
        if control.index < label.index then
            first, last = control.last + 1, label.index - 1
        end
        local separated = false
        for i = first, last do
            local node = nodes[i]
            local in_button = node.parent and node.parent.role == "AXButton"
            separated = separated or (node.role == "AXStaticText" and not in_button)
        end
        if not separated then
            table.insert(found, control)
        end
    end
    return found
end

local function only_match(buttons, wanted, other)
    local match
    for _, button in ipairs(buttons) do
        if has_word(button, wanted) and not has_word(button, other) then
            if match then
                return nil
            end
            match = button
        end
    end
    return match
end

-- Finds the control next to one of `size_labels`, looking in ever larger surroundings of the label.
-- words = { { larger = {...}, smaller = {...} }, ... } in order of preference.
-- Returns { slider = element } or { button = element }; or nil and the texts of buttons that were
-- near the label but could not be identified. It never guesses between buttons that carry text.
function M.size_control(nodes, size_labels, words, want_larger)
    local unknown = {}
    for _, label in ipairs(M.labels(nodes, size_labels)) do
        local area = label.parent
        while area do
            local sliders = beside(nodes, label, within(nodes, area, "AXSlider"))
            if #sliders == 1 then
                return { slider = sliders[1].element }
            end
            local buttons = beside(nodes, label, within(nodes, area, "AXButton"))
            for _, pair in ipairs(words) do
                local wanted = want_larger and pair.larger or pair.smaller
                local other = want_larger and pair.smaller or pair.larger
                local button = only_match(buttons, wanted, other)
                if button then
                    return { button = button.element }
                end
            end
            if #buttons >= 2 then
                if #buttons == 2 and area.parent and #texts(buttons[1]) + #texts(buttons[2]) == 0 then
                    -- Two buttons without any text beside the size label: smaller comes first.
                    return { button = (want_larger and buttons[2] or buttons[1]).element }
                end
                for _, button in ipairs(buttons) do
                    table.insert(unknown, texts(button)[1])
                end
                -- These are the size buttons; anything further away belongs to something else.
                break
            end
            if #sliders > 1 then
                break
            end
            area = area.parent
        end
    end
    return nil, unknown
end

-- The slider of a window that has exactly one. A window that was not read completely may have more.
function M.only_slider(nodes)
    if nodes.truncated then
        return nil
    end
    local sliders = nodes[1] and within(nodes, nodes[1], "AXSlider") or {}
    return #sliders == 1 and { slider = sliders[1].element } or nil
end

return M
