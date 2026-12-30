-- The controls and script panels use the same shapes and motion.
local mp = require "mp"
local theme = ...
local color, draw
if type(theme) ~= "table" then
    color, draw = require "color", require "draw"
else
    -- Do not change another script's search path or shadow its modules.
    color = dofile(theme.dir .. "/color.lua")
    draw = assert(loadfile(theme.dir .. "/draw.lua"))(color)
end
local ui = { draw = draw, color = color }

local function clamp(x, a, b) return math.max(a, math.min(b, x)) end

-- On two displays mpv may report the slower one. Its estimate while playing is more accurate.
function ui.period(measured)
    local fps = mp.get_property_number("display-fps", 60)
    measured = mp.get_property_number("estimated-display-fps") or measured
    if measured and measured > fps * 1.1 then fps = measured end
    return 1 / clamp(fps, 24, 240), measured
end

local spent = 0
function ui.next_frame(paused, period, due, now, sent)
    if paused then
        -- A paused mpv draws once per refresh at most, and who asks a moment too early waits for
        -- another whole one: 90 pictures per second instead of 180. So a little slower than the screen.
        spent = math.min(sent - now, spent * 1.05 + 0.00001)
        return sent - spent + period + 0.0002
    else
        -- from when this frame was due, or every frame would come a little later than the screen
        return math.max(due + period, now)
    end
end

-- The old text goes, then the new one comes.
function ui.swap(now, start, before, after, a)
    local t = now - start
    if t >= 0.15 then return after, a, nil end
    ui.moving = true
    if t < 0.06 then return before, a * (1 - t / 0.06), start end
    return after, a * (t - 0.06) / 0.09, start
end

local Spring = {}
Spring.__index = Spring
-- The defaults overshoot by 8%, like the title bar buttons of KDE Expressive.
-- `rest` is how near to its end a spring stops. One that counts in pixels stops at 0.05: nobody sees the
-- rest of its way, and it took a third of all frames.
function ui.spring(x, k, d, rest)
    return setmetatable({ x = x, t = x, v = 0, k = k or 375, d = d or 24, rest = rest or 0.002 }, Spring)
end
function Spring:step(dt)
    if self.x == self.t and self.v == 0 then return self.x end
    local n = math.max(1, math.ceil(dt / 0.004))
    local h = dt / n
    for _ = 1, n do
        self.v = self.v + (self.k * (self.t - self.x) - self.d * self.v) * h
        self.x = self.x + self.v * h
    end
    if math.abs(self.v) < 10 * self.rest and math.abs(self.t - self.x) < self.rest then self.x, self.v = self.t, 0 else ui.moving = true end
    return self.x
end
function Spring:set(x) self.x, self.t, self.v = x, x, 0 end

function ui.plate(put, S, x, y, w, h, l, a, fill, r)
    local path = draw.rect(x, y, w, h, l, r)
    put(draw.shadow(path, a, 5 * S, nil, draw.hole(x, y, w, h, math.min(math.max(l, r or l), w / 2, h / 2))))
    put(draw.shape(path, fill, a))
end

-- The menu becomes solid before its contents appear.
function ui.surface(put, C, S, x, y, w, h, tall)
    local a = clamp(h / (50 * S), 0, 1)
    ui.plate(put, S, x, y, w, h, 20 * S, a, C.surface)
    return clamp(h / tall * 1.6 - 0.6, 0, 1) * a
end

function ui.row(put, C, S, row, active, pressed, first, last, rx, ry, rw, inside, rows, dt)
    row.tint = row.tint or ui.spring(active and 1 or 0, 500, 44)
    row.round = row.round or ui.spring((active or row.chosen) and 14 or 4, 500, 44, 0.05)
    row.tint.t = pressed and 1.2 or active and 1 or 0
    row.round.t = pressed and 8 or (active or row.chosen) and 14 or 4
    local fill = color.mix(row.chosen and C.tone or C.box, row.chosen and C.press or C.hover, clamp(row.tint:step(dt), 0, 1.2))
    local round = row.round:step(dt)
    if not put then return end -- just outside a scrolling menu the next rows only get ready
    -- the group is rounder at its ends
    put(draw.shape(draw.rect(rx, ry, rw, 32 * S, (first or last) and 14 * S or round * S), fill, inside, rows))
    if first ~= last then put(draw.shape(draw.rect(rx, first and ry + 16 * S or ry, rw, 16 * S, round * S), fill, inside, rows)) end
end

-- The track starts at x, y in a strip 40 high (or wide, for a vertical slider).
function ui.slider(put, C, S, x, y, length, head_at, drag, a, vertical, parts, muted)
    parts = parts or { { 0, length } }
    local function box(from, to, thick, low, high)
        if vertical then return draw.standing(x + (40 - thick) / 2 * S, y + (length - to) * S, thick * S, (to - from) * S, low * S, high * S) end
        return draw.rect(x + from * S, y + (40 - thick) / 2 * S, (to - from) * S, thick * S, low * S, high * S)
    end
    head_at = clamp(head_at, 2, length - 2)
    local thick = drag and 3 or 2 -- half of it
    for i, part in ipairs(parts) do
        local low, high = i == 1 and 8 or 3, i == #parts and 8 or 3
        local filled, rest = math.min(part[2], head_at - thick - 4), math.max(part[1], head_at + thick + 4)
        if filled > part[1] + 1 then
            put(draw.shape(box(part[1], filled, 16, low, filled < part[2] and 3 or high),
                muted and C.track_hot or i == 2 and C.ink or C.primary, a))
        end
        if rest < part[2] - 1 then put(draw.shape(box(rest, part[2], 16, rest > part[1] and 3 or low, high), C.track, a)) end
    end
    put(draw.shape(box(head_at - thick, head_at + thick, 32, thick, thick), C.ink, a))
end

return ui
