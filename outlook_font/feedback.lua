-- Feedback concern: the on-screen overlay, notifications and the menubar icon.
local M = {}

-- The product name on every surface.
M.NAME = "Text Size for Outlook"

local BOLD, REGULAR = "Helvetica-Bold", "Helvetica"
local MARGIN = 32

local THEMES = {
    light = { panel = { hex = "#FFFFFF" }, ink = { hex = "#000000" }, accent = { hex = "#000000" } },
    dark = { panel = { hex = "#1E1E1E" }, ink = { hex = "#FFFFFF" }, accent = { hex = "#FFD60A" } },
}

-- The mark: an "A" with a triangle for larger and one for smaller, on an 18x18 point grid.
-- The A is one closed path; the counter is joined to the outline at its apex.
local MARK = {
    {
        { 4.85, 3 },
        { 6.25, 3 },
        { 6.25, 5 },
        { 4.45, 10.3 },
        { 8.05, 10.3 },
        { 6.25, 5 },
        { 6.25, 3 },
        { 7.65, 3 },
        { 12.5, 15 },
        { 9.7, 15 },
        { 8.85, 12.5 },
        { 3.65, 12.5 },
        { 2.8, 15 },
        { 0, 15 },
    },
    { { 13, 7.8 }, { 15.5, 3.6 }, { 18, 7.8 } },
    { { 13, 10.2 }, { 18, 10.2 }, { 15.5, 14.4 } },
}

local function shape(points, color, x, y)
    local coordinates = {}
    for i, point in ipairs(points) do
        coordinates[i] = { x = point[1] + (x or 0), y = point[2] + (y or 0) }
    end
    return { type = "segments", action = "fill", closed = true, fillColor = color, coordinates = coordinates }
end

-- Returns the menubar icon as an hs.image, or nil if it cannot be drawn.
function M.menubar_icon(canvas)
    local ok, image = pcall(function()
        local c = canvas.new({ x = 0, y = 0, w = 18, h = 18 })
        for i, points in ipairs(MARK) do
            c[i] = shape(points, { white = 0 })
        end
        local result = c:imageFromCanvas()
        c:delete()
        return result
    end)
    return ok and image or nil
end

-- Creates a feedback object. deps holds the hs modules notify, canvas, screen, timer and host.
function M.new(deps)
    local fb = {}
    -- Only one overlay exists at a time; a new one replaces it at once.
    local canvas, timer

    local function dismiss()
        if timer then
            timer:stop()
            timer = nil
        end
        if canvas then
            canvas:delete()
            canvas = nil
        end
    end
    fb.dismiss = dismiss

    -- With `keep` the notification stays in Notification Center until the user removes it.
    function fb.notify(title, message, keep)
        deps.notify
            .new({
                title = tostring(title or ""),
                informativeText = tostring(message or ""),
                autoWithdraw = not keep,
                withdrawAfter = keep and 0 or 3,
            })
            :send()
    end

    local function text(content, font, size, color, x, y, w, h)
        return {
            type = "text",
            text = content,
            textFont = font,
            textSize = size,
            textColor = color,
            textAlignment = "left",
            frame = { x = x, y = y, w = w, h = h },
        }
    end

    -- Shows a panel for `seconds` (nil: until the next call). panel:
    --   title, detail   texts; detail may be nil
    --   direction       "larger" | "smaller" | nil: draws a triangle
    --   steps           { current, count } | nil: draws a scale instead of the triangle
    --   wide            true for messages that need more than a few words
    -- Returns true if the panel is on screen.
    function fb.overlay(panel, seconds)
        dismiss()
        local screen = deps.screen.mainScreen()
        if not screen then
            return false
        end
        local area = screen:fullFrame()
        local theme = deps.host.interfaceStyle() == "Dark" and THEMES.dark or THEMES.light
        local glyph = (panel.steps or panel.direction) and 88 or 0
        local width = math.min(panel.wide and 600 or 480, area.w - 40)
        local text_width = width - 2 * MARGIN - (glyph > 0 and glyph + 16 or 0)
        local title_size = panel.wide and 32 or 48

        local c = deps.canvas.new({ x = area.x, y = area.y, w = width, h = 164 })
        if not c then
            return false
        end
        canvas = c

        -- Measure first: element 1 is a scratch text until the background replaces it below.
        local function natural_width(content, font, size)
            c[1] = text(content, font, size, theme.ink, 0, 0, text_width, 60)
            return c:minimumTextSize(1, content).w
        end
        -- A long (for example translated) title shrinks to fit one line.
        local fit = text_width / (natural_width(panel.title, BOLD, title_size) + 4)
        title_size = math.max(20, math.floor(title_size * math.min(1, fit)))
        local title_height = math.ceil(title_size * 1.3)
        local detail_height = 0
        if panel.detail then
            -- Word wrap wastes some of each line, hence the factor. If a line more is needed after
            -- all, the frame below reaches into the bottom padding.
            local lines = math.ceil(natural_width(panel.detail, REGULAR, 24) * 1.06 / text_width)
            detail_height = lines * 30 + 6
        end
        local content = title_height + detail_height
        local height = math.max(glyph > 0 and 148 or 0, content + 2 * 28)
        local top = (height - content) / 2

        c[1] = {
            type = "rectangle",
            action = "strokeAndFill",
            frame = { x = 2, y = 2, w = width - 4, h = height - 4 },
            fillColor = theme.panel,
            strokeColor = theme.accent,
            strokeWidth = 4,
            roundedRectRadii = { xRadius = 18, yRadius = 18 },
        }
        c[2] = text(panel.title, BOLD, title_size, theme.ink, MARGIN, top, text_width, title_height)
        if panel.detail then
            c[3] =
                text(panel.detail, REGULAR, 24, theme.ink, MARGIN, top + title_height, text_width, detail_height + 24)
        end

        local next_index = panel.detail and 4 or 3
        local left, bottom = width - MARGIN - glyph, (height + 88) / 2
        if panel.steps then
            local current, count = panel.steps[1], panel.steps[2]
            local gap = 6
            local column = (glyph - gap * (count - 1)) / count
            for i = 1, count do
                local column_height = 30 + 58 * (count > 1 and (i - 1) / (count - 1) or 1)
                c[next_index] = {
                    type = "rectangle",
                    action = i <= current and "strokeAndFill" or "stroke",
                    frame = {
                        x = left + (i - 1) * (column + gap) + 1.5,
                        y = bottom - column_height + 1.5,
                        w = column - 3,
                        h = column_height - 3,
                    },
                    fillColor = theme.accent,
                    strokeColor = theme.accent,
                    strokeWidth = 3,
                }
                next_index = next_index + 1
            end
        elseif panel.direction then
            local points = panel.direction == "larger" and { { 0, 74 }, { 44, 0 }, { 88, 74 } }
                or { { 0, 0 }, { 88, 0 }, { 44, 74 } }
            c[next_index] = shape(points, theme.accent, left, (height - 74) / 2)
        end

        c:frame({
            x = area.x + (area.w - width) / 2,
            y = area.y + (area.h - height) / 2,
            w = width,
            h = height,
        })
        -- Show on every Space, also next to a full-screen Outlook.
        c:behaviorAsLabels({ "canJoinAllSpaces", "fullScreenAuxiliary" })
        c:show()

        if seconds then
            timer = deps.timer.doAfter(seconds, dismiss)
        end
        return true
    end

    return fb
end

return M
