-- Shapes, icons and text as ASS events.

local mp = require "mp"
local color = type(...) == "table" and ... or require "color"

local draw = {}
local K = 1 - 0.5522848 -- from the corner to the control point of a quarter circle
-- Paths are in whole 16ths of a pixel (\p5): shorter and faster to write, and mpv reads them again for every picture.
-- %d cuts the rest off, so half of one is added before.
local FINE = 16
draw.fine = FINE

local function clamp(x, a, b) return math.max(a, math.min(b, x)) end

local function alpha(a) return ("&H%02X&"):format(math.floor((1 - clamp(a, 0, 1)) * 255 + 0.5)) end

local rects = {}

-- A rectangle whose left and right corners have their own radius.
function draw.rect(x, y, w, h, l, r)
    if w < 0.5 or h < 0.5 then return "" end
    r = r or l
    local most = math.min(w, h) / 2
    l, r = clamp(l, 0, most), clamp(r, 0, most)
    -- Keep a bounded set of recent paths, even when the window is moving.
    -- Evenly spaced chapters must not share a slot: they would push each other out in every frame.
    local slot = math.floor(x * 7 + y * 13 + w * 31 + h * 3) % 1024
    local prev = rects[slot]
    if prev and prev.x == x and prev.y == y and prev.w == w and prev.h == h and prev.l == l and prev.r == r then return prev.path end
    local key = { x = x, y = y, w = w, h = h, l = l, r = r }
    x, y, w, h, l, r = x * FINE + 0.5, y * FINE + 0.5, w * FINE, h * FINE, l * FINE, r * FINE
    local x2, y2, a, b = x + w, y + h, l * K, r * K
    local path = ("m %d %d l %d %d b %d %d %d %d %d %d l %d %d b %d %d %d %d %d %d "
        .. "l %d %d b %d %d %d %d %d %d l %d %d b %d %d %d %d %d %d "):format(
        x + l, y, x2 - r, y, x2 - b, y, x2, y + b, x2, y + r,
        x2, y2 - r, x2, y2 - b, x2 - b, y2, x2 - r, y2,
        x + l, y2, x + a, y2, x, y2 - a, x, y2 - l,
        x, y + l, x, y + a, x + a, y, x + l, y)
    key.path = path
    rects[slot] = key
    return path
end

-- The same, standing up: the corners at the bottom and the top have their own radius.
function draw.standing(x, y, w, h, bottom, top)
    return (draw.rect(y, x, h, w, top, bottom):gsub("(-?%d+) (-?%d+)", "%2 %1"))
end

-- A piece of the top edge: it flows into the edge of the window through inverted corners.
-- left and right say whether the piece touches that side of the window.
function draw.edge(x0, x1, y, r, f, left, right, width)
    x0, x1, y, width, r, f = x0 * FINE + 0.5, x1 * FINE + 0.5, y * FINE + 0.5, width * FINE, r * FINE, f * FINE
    local up, k, out = -200 * FINE, K, 200 * FINE
    local p = { ("m %d %d"):format(left and -out or x0 - f, up) }
    local function add(...) p[#p + 1] = (...) end
    if right then
        add(("l %d %d l %d %d"):format(width + out, up, width + out, y + f))
        add(("l %d %d b %d %d %d %d %d %d"):format(width, y + f, width, y + f * k, width - f * k, y, width - f, y))
    else
        local top = y - draw.edge_height * FINE
        add(("l %d %d l %d %d"):format(x1 + f, up, x1 + f, top))
        add(("b %d %d %d %d %d %d"):format(x1 + f * k, top, x1, top + f * k, x1, top + f))
        add(("l %d %d b %d %d %d %d %d %d"):format(x1, y - r, x1, y - r * k, x1 - r * k, y, x1 - r, y))
    end
    if left then
        add(("l %d %d b %d %d %d %d %d %d"):format(f, y, f * k, y, 0, y + f * k, 0, y + f))
        add(("l %d %d"):format(-out, y + f))
    else
        local top = y - draw.edge_height * FINE
        add(("l %d %d b %d %d %d %d %d %d"):format(x0 + r, y, x0 + r * k, y, x0, y - r * k, x0, y - r))
        add(("l %d %d b %d %d %d %d %d %d"):format(x0, top + f, x0, top + f * k, x0 - f * k, top, x0 - f, top))
    end
    return table.concat(p, " ")
end
draw.edge_height = 40

-- A polygon of { x, y, radius } with round corners, which may also point inwards.
function draw.rounded(points)
    local out, n = {}, #points
    for i, p in ipairs(points) do
        local before, after = points[(i - 2) % n + 1], points[i % n + 1]
        local x, y, round = p[1] * FINE + 0.5, p[2] * FINE + 0.5, p[3] * FINE
        local ax, ay, bx, by = before[1] - p[1], before[2] - p[2], after[1] - p[1], after[2] - p[2]
        local al, bl = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
        ax, ay, bx, by = ax / al, ay / al, bx / bl, by / bl
        local angle = math.acos(clamp(ax * bx + ay * by, -1, 1))
        local cut = round / math.tan(angle / 2)
        local reach = cut - 4 / 3 * math.tan((math.pi - angle) / 4) * round
        out[i] = ("%s %d %d b %d %d %d %d %d %d"):format(i == 1 and "m" or "l",
            x + ax * cut, y + ay * cut, x + ax * reach, y + ay * reach,
            x + bx * reach, y + by * reach, x + bx * cut, y + by * cut)
    end
    return table.concat(out, " ") .. " "
end

function draw.polygon(points)
    local out = {}
    for i, p in ipairs(points) do out[i] = ("%s%d %d"):format(i == 1 and "m " or i == 2 and "l " or "", p[1] * FINE + 0.5, p[2] * FINE + 0.5) end
    return table.concat(out, " ") .. " "
end

-- How far down everything is drawn from here on: what slides in keeps its paths, see draw.shape.
-- In eighths of a pixel, as libass places everything: a smaller step would send all again for the same picture.
draw.down = 0
function draw.eighth(v) return math.floor(v * 8 + 0.5) / 8 end

-- x and y move the path: mpv keeps the finished picture of one that only moves, and draws a changed one anew.
function draw.shape(path, fill, a, extra, x, y)
    if path == "" or a <= 0.004 then return nil end
    return ("{\\an7\\pos(%.2f,%.2f)\\bord0\\shad0\\1c%s\\1a%s%s\\p5}%s"):format(x or 0, (y or 0) + draw.down, color.ass(fill), alpha(a), extra or "", path)
end

-- Leaves out what lies under something solid with corners of r. mpv sends every pixel of every layer to the
-- graphics card again for each picture, also the ones that nobody can see.
function draw.hole(x, y, w, h, r)
    -- between the round ends, or as far into the corners as a rectangle fits
    local wide = (w - 2 * r) * h > (w - 0.6 * r) * (h - 0.6 * r)
    local dx, dy = wide and r or 0.3 * r, wide and 0 or 0.3 * r
    local x0, y0, x1, y1 = math.ceil(x + dx + 1), math.ceil(y + dy + 1), math.floor(x + w - dx - 1), math.floor(y + h - dy - 1)
    -- a small hole costs more, in four pieces instead of one, than it saves
    return x1 > x0 and y1 > y0 and (x1 - x0) * (y1 - y0) > 8000 and ("\\iclip(%d,%d,%d,%d)"):format(x0, y0, x1, y1) or ""
end

function draw.shadow(path, a, blur, x, hole, y)
    return draw.shape(path, { 0, 0, 0 }, a * 0.34, ("\\blur%.1f%s"):format(blur, a == 1 and hole or ""), x, y)
end

-- Icons: outlines on a 24 grid, in the path language of SVG -------------------

draw.icons = {
    left = "M14.5 7L9.5 12L14.5 17",
    right = "M9.5 7L14.5 12L9.5 17",
    minus = "M6 12H18",
    plus = "M6 12H18M12 6V18",
    arrow = "M4 12H20M14 6L20 12L14 18",
    previous = "M17.5 7V17L10 12ZM6.5 7V17",
    next = "M6.5 7V17L14 12ZM17.5 7V17",
    playlist = "M5 7H17M5 12H12M5 17H12M15.5 12V18L20 15Z",
    subtitles = "M6.5 6H17.5A2.5 2.5 0 0 1 20 8.5V15.5A2.5 2.5 0 0 1 17.5 18H6.5A2.5 2.5 0 0 1 4 15.5V8.5A2.5 2.5 0 0 1 6.5 6ZM7.5 14.2H12.5M15.5 14.2H16.5M7.5 10.7H8.5M11.5 10.7H16.5",
    audio = "M5 10.5V13.5M8.5 8V16M12 5.5V18.5M15.5 8.5V15.5M19 10.5V13.5",
    video = "M6.5 6H17.5A2.5 2.5 0 0 1 20 8.5V15.5A2.5 2.5 0 0 1 17.5 18H6.5A2.5 2.5 0 0 1 4 15.5V8.5A2.5 2.5 0 0 1 6.5 6ZM8.5 6V18M15.5 6V18M4 12H8.5M15.5 12H20",
    fullscreen = "M5.5 9.5V7A1.5 1.5 0 0 1 7 5.5H9.5M14.5 5.5H17A1.5 1.5 0 0 1 18.5 7V9.5M18.5 14.5V17A1.5 1.5 0 0 1 17 18.5H14.5M9.5 18.5H7A1.5 1.5 0 0 1 5.5 17V14.5",
    window = "M9.5 5.5V8A1.5 1.5 0 0 1 8 9.5H5.5M18.5 9.5H16A1.5 1.5 0 0 1 14.5 8V5.5M14.5 18.5V16A1.5 1.5 0 0 1 16 14.5H18.5M5.5 14.5H8A1.5 1.5 0 0 1 9.5 16V18.5",
    menu = "M5 7H19M5 12H19M5 17H19",
    shuffle = "M5 8H8L13 16H19M5 16H8L9.6 13.4M11.4 10.6L13 8H19M17 6L19 8L17 10M17 14L19 16L17 18",
    ["loop-file"] = "M7 7H16A3 3 0 0 1 19 10V11M17 17H8A3 3 0 0 1 5 14V13M9 4.5L6.5 7L9 9.5M15 14.5L17.5 17L15 19.5",
    ["loop-playlist"] = "M7 6H16A3 3 0 0 1 19 9V11M17 18H8A3 3 0 0 1 5 15V13M9 3.5L6.5 6L9 8.5M15 15.5L17.5 18L15 20.5M9.5 12H14.5",
    minimize = "M7 12H17",
    maximize = "M7 9A2 2 0 0 1 9 7H15A2 2 0 0 1 17 9V15A2 2 0 0 1 15 17H9A2 2 0 0 1 7 15Z",
    restore = "M7 11.5A1.5 1.5 0 0 1 8.5 10H12.5A1.5 1.5 0 0 1 14 11.5V15.5A1.5 1.5 0 0 1 12.5 17H8.5A1.5 1.5 0 0 1 7 15.5ZM10.5 7H15A2 2 0 0 1 17 9V13.5",
    close = "M8 8L16 16M16 8L8 16",
    volume = "M4.5 10H7L11 6.5V17.5L7 14H4.5ZM14 9.6A3.4 3.4 0 0 1 14 14.4M16.4 7.2A6.8 6.8 0 0 1 16.4 16.8",
    muted = "M4.5 10H7L11 6.5V17.5L7 14H4.5ZM14.5 9.8L18.9 14.2M18.9 9.8L14.5 14.2",
    search = "M10.5 5.5A5 5 0 0 1 10.5 15.5A5 5 0 0 1 10.5 5.5ZM14.5 14.5L18.5 18.5",
    check = "M6.5 12.5L10.5 16.5L17.5 8.5",
    -- for buttons of your own
    camera = "M5 9A2 2 0 0 1 7 7H8.5L10 5H14L15.5 7H17A2 2 0 0 1 19 9V16A2 2 0 0 1 17 18H7A2 2 0 0 1 5 16ZM12 9.5A3 3 0 0 1 12 15.5A3 3 0 0 1 12 9.5Z",
    star = "M12 5L14 10L19 10.3L15.2 13.5L16.5 18.5L12 15.7L7.5 18.5L8.8 13.5L5 10.3L10 10Z",
    heart = "M12 18.5L5.8 12A3.8 3.8 0 0 1 12 7.8A3.8 3.8 0 0 1 18.2 12Z",
    folder = "M4 8A2 2 0 0 1 6 6H9.5L11.5 8.5H18A2 2 0 0 1 20 10.5V16A2 2 0 0 1 18 18H6A2 2 0 0 1 4 16Z",
    scissors = "M7 5A2.5 2.5 0 0 1 7 10A2.5 2.5 0 0 1 7 5ZM7 14A2.5 2.5 0 0 1 7 19A2.5 2.5 0 0 1 7 14ZM9 9L19 18M9 15L19 6",
    speed = "M5.5 17A8 8 0 1 1 18.5 17M12 13L15.5 9",
}

local function arc(out, x0, y0, r, large, sweep, x, y)
    local dx, dy = (x0 - x) / 2, (y0 - y) / 2
    local d2 = dx * dx + dy * dy
    r = math.max(r, math.sqrt(d2))
    local m = math.sqrt(math.max(0, (r * r - d2) / d2)) * (large == sweep and -1 or 1)
    local cx, cy = m * dy + (x0 + x) / 2, -m * dx + (y0 + y) / 2
    local from, to = math.atan2(y0 - cy, x0 - cx), math.atan2(y - cy, x - cx)
    if sweep and to < from then to = to + 2 * math.pi elseif not sweep and to > from then to = to - 2 * math.pi end
    local steps = math.max(2, math.ceil(math.abs(to - from) / 0.26))
    for i = 1, steps do
        local at = from + (to - from) * i / steps
        out[#out + 1] = { cx + r * math.cos(at), cy + r * math.sin(at) }
    end
end

-- The lines of an icon, as lists of points.
local function trace(path)
    local lines, line, x, y = {}, nil, 0, 0
    for command, rest in path:gmatch("(%a)([^%a]*)") do
        local v = {}
        for number in rest:gmatch("-?[%d.]+") do v[#v + 1] = tonumber(number) end
        if command == "M" then
            line = {}
            lines[#lines + 1] = line
            x, y = v[1], v[2]
            line[1] = { x, y }
        elseif command == "Z" then
            line[#line + 1] = { line[1][1], line[1][2] }
        elseif command == "A" then
            arc(line, x, y, v[1], v[4] == 1, v[5] == 1, v[6], v[7])
            x, y = v[6], v[7]
        else
            if command == "H" then x = v[1] elseif command == "V" then y = v[1] else x, y = v[1], v[2] end
            line[#line + 1] = { x, y }
        end
    end
    return lines
end

local traced, paths = {}, {}

local function icon_path(name, at_x, at_y, scale, rotation)
    local prev = paths[name]
    if prev and prev.x == at_x and prev.y == at_y and prev.scale == scale and prev.rotation == rotation then return prev.path end
    traced[name] = traced[name] or trace(draw.icons[name])
    local cos, sin = math.cos(rotation) * scale * FINE, math.sin(rotation) * scale * FINE
    local x, y = at_x * FINE + 0.5, at_y * FINE + 0.5
    local out = {}
    for _, line in ipairs(traced[name]) do
        local start = #out
        for i, p in ipairs(line) do
            local dx, dy = p[1] - 12, p[2] - 12
            out[start + i] = ("%d %d"):format(x + dx * cos - dy * sin, y + dx * sin + dy * cos)
        end
        -- Retrace the line so only the stroke shows.
        for i = #line - 1, 1, -1 do out[#out + 1] = out[start + i] end
        out[start + 1], out[start + 2] = "m " .. out[start + 1], "l " .. out[start + 2]
    end
    local path = table.concat(out, " ")
    paths[name] = { x = at_x, y = at_y, scale = scale, rotation = rotation, path = path }
    return path
end

function draw.icon(name, x, y, scale, rotation, ink, a, extra)
    if a <= 0.004 then return nil end
    local c, t = color.ass(ink), alpha(a)
    return ("{\\an7\\pos(0,%.2f)\\shad0\\bord%.2f\\1c%s\\3c%s\\1a%s\\3a%s%s\\p5}%s"):format(
        draw.down, 0.9 * scale, c, c, t, t, extra or "", icon_path(name, x, y, scale, rotation))
end

-- Text -----------------------------------------------------------------------

draw.font = "sans-serif"
local LINE = 1.3 -- height of a line against the size of the letters, before the font is measured

local escaped, widths, count = {}, {}, 0

local function escape(text)
    text = text:gsub("\1", "") -- ends a text in the list of commands: the title of a file could go on with commands
    -- Asking mpv waits for the player, which takes 10 ms and more while it seeks. Few texts need it.
    if not text:find("^ ") and not text:find("[{\\%c\253-\255]") then return text end
    if not escaped[text] then
        escaped[text] = mp.command_native({ "escape-ass", (text:gsub("[\r\n]+", " ")) }) or text
    end
    return escaped[text]
end

local probe
local function bounds_of(data)
    local w, h = mp.get_osd_size()
    if not w or w < 1 then return end
    probe = probe or mp.create_osd_overlay("ass-events")
    probe.hidden, probe.compute_bounds, probe.res_x, probe.res_y, probe.data = true, true, w, h, data
    return probe:update()
end

local fonts = {}
-- Fonts differ in how tall their digits are within a line, and how far below its middle they stand:
-- the line for digits of 0.7, and the way down, both for a size of 1.
-- Only the top edge of a measurement is exact, so the bottom is measured upside down.
local function font()
    local found = fonts[draw.font]
    if found then return found end
    local function top(turn)
        local bounds = bounds_of(("{\\an5\\pos(150,150)\\frz%d\\fn%s\\fs200\\b600\\bord0\\shad0}0"):format(turn, draw.font))
        return bounds and bounds.y0
    end
    local up, down = top(0), top(180)
    if not up or not down or up + down >= 300 then return { line = LINE, drop = 0 } end
    local line = clamp(0.7 * 200 / (300 - up - down), 1, 2)
    fonts[draw.font] = { line = line, drop = (up - down) / 2 / 200 * line }
    return fonts[draw.font]
end

local function style(size, weight) return ("\\fn%s\\fs%.2f\\b%d\\bord0\\shad0"):format(draw.font, size * font().line, weight or 500) end

local function right_edge(text, size, weight)
    local bounds = bounds_of(("{\\an7\\pos(0,0)%s}%s"):format(style(size, weight), escape(text)))
    return bounds and bounds.x1
end

function draw.text(text, x, y, size, ink, a, o)
    if a <= 0.004 or text == "" then return nil end
    o = o or {}
    return ("{\\an%d\\pos(%.2f,%.2f)\\q2%s\\1c%s\\1a%s%s}%s"):format(
        o.an or 5, x, y - font().drop * size + draw.down, style(size, o.weight), color.ass(ink), alpha(a), o.extra or "", escape(text))
end

-- Slow, about 5 ms, so every answer is kept.
function draw.width(text, size, weight, exact)
    if text == "" then return 0 end
    if not exact then text = text:gsub("%d", "0") end -- so that a clock keeps its width
    local key = ("%s|%.1f|%d|%s"):format(draw.font, size, weight or 500, text)
    if not widths[key] then
        if count > 2000 then widths, escaped, count = {}, {}, 0 end
        -- mpv rounds the last letter up to 16 pixels, so end with the same one and take it off again
        local stop = ("%s|%.1f|%d"):format(draw.font, size, weight or 500)
        widths[stop] = widths[stop] or right_edge("|", size, weight)
        local edge = widths[stop] and right_edge(text .. "|", size, weight)
        if not edge then return #text * size * 0.55 end
        widths[key] = edge - widths[stop]
        count = count + 1
    end
    return widths[key]
end

local fitted = {}
-- The text, or as much of it as fits, with an ellipsis.
function draw.fit(text, size, weight, most)
    local width = draw.width(text, size, weight)
    if width <= most then return text, width end
    local key = ("%s|%.1f|%d|%d|%s"):format(draw.font, size, weight or 500, most, text)
    if not fitted[key] then
        local letters = {}
        for letter in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do letters[#letters + 1] = letter end
        local low, high = 0, #letters
        while low < high do
            local middle = math.ceil((low + high) / 2)
            if draw.width(table.concat(letters, "", 1, middle) .. "…", size, weight) <= most then low = middle else high = middle - 1 end
        end
        local short = table.concat(letters, "", 1, low):gsub("%s+$", "") .. "…"
        fitted[key] = { short, draw.width(short, size, weight) }
    end
    return fitted[key][1], fitted[key][2]
end

-- The text in lines of at most this width, the last one with an ellipsis if they are not enough.
function draw.wrap(text, size, weight, most, count)
    local lines, line = {}, ""
    if draw.width(text, size, weight) <= most then return { text } end
    for word, at in text:gmatch("(%S+)()") do
        local longer = line == "" and word or line .. " " .. word
        if line ~= "" and draw.width(longer, size, weight) > most then
            lines[#lines + 1], longer = line, word
            if #lines == count - 1 then
                line = word .. text:sub(at)
                break
            end
        end
        line = longer
    end
    lines[#lines + 1] = line
    for i, one in ipairs(lines) do lines[i] = draw.fit(one, size, weight, most) end
    return lines
end

-- Pictures -------------------------------------------------------------------

-- Row y of a picture, clear outside of the round corners. dy is how far it is from their middle.
local function round_row(data, w, y, n, r, dy)
    dy = math.max(0, dy)
    local from, left, right, i = y * w * 4, "", "", 0
    local function faded(column, share)
        local b, g, red, a = data:byte(from + column * 4 + 1, from + column * 4 + 4)
        return string.char(math.floor(b * share), math.floor(g * share), math.floor(red * share), math.floor(a * share))
    end
    while i < n do
        local dx = math.max(0, r - i - 0.5)
        local share = math.max(0, r - math.sqrt(dx * dx + dy * dy) + 0.5)
        if share >= 1 then break end
        left, right = left .. faded(i, share), faded(w - 1 - i, share) .. right
        i = i + 1
    end
    return left .. data:sub(from + i * 4 + 1, from + (w - i) * 4) .. right
end

-- The pixels (bgra) of a picture with round corners, and their width: mpv keeps rows of a multiple of 16 pixels, and
-- reads a file with others row by row, for every step the picture moves. So it gets clear pixels on the right.
-- (Only a longer stride does not do: mpv then misses the last rows.)
function draw.round(data, w, h, r)
    r = math.min(r, w / 2, h / 2)
    local n, wide = math.ceil(r), math.ceil(w / 16) * 16
    local rows, gap = {}, ("\0"):rep((wide - w) * 4)
    for y = 0, h - 1 do
        rows[y + 1] = (y < n and round_row(data, w, y, n, r, r - y - 0.5) or y >= h - n and round_row(data, w, y, n, r, r - h + y + 0.5)
            or data:sub(y * w * 4 + 1, (y + 1) * w * 4)) .. gap
    end
    return table.concat(rows), wide
end

return draw
