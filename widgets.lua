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
-- But that is an average: on another display it needs 15 s to forget the one before, and paused it never does.
local shown, stale, measured, seen
local owed = 0
function ui.period()
    local fps, estimate = mp.get_property_number("display-fps", 60), mp.get_property_number("estimated-display-fps")
    if shown and fps ~= shown then stale, measured, seen, owed = estimate, nil, nil, 0 end
    shown = fps
    if stale and estimate and (estimate == stale or estimate < stale * 0.99) then
        measured = nil
        if estimate < fps * 1.1 then stale = nil end -- it has arrived
    elseif stale and not measured and (not seen or estimate == seen) then seen = estimate -- a pause may have stopped it on its way
    else measured = estimate or measured end
    return 1 / clamp(measured and measured > fps * 1.1 and measured or fps, 24, 240)
end

-- Motion goes in whole refreshes of the screen, which is how it is seen. Then the same motion makes the same shapes every
-- time, and mpv has them already. What a step leaves out is owed to the next ones.
function ui.steps(dt, period)
    owed = math.max(owed, -1) + dt / period
    local n = math.max(1, math.floor(owed + 0.25))
    owed = owed - n
    return math.min(0.034, n * period)
end

-- mpv takes the layers at one moment of each refresh, and only its display thread knows when. That thread answers this
-- right after that moment, or at once while it has nothing to do.
local function ask()
    mp.get_property_native("display-names")
    return mp.get_time()
end

local phase, asked = nil, -1
local need = 0.001 -- from when a frame is due until mpv has it, with room for a slow one
local AHEAD = 0.0014
local drawn, spent = 0, 0
-- Paused, mpv draws when it is asked to. Who asks a moment too early waits for another whole refresh, unless
-- something wakes the display thread again. So a frame comes early, and this gives the exact beat.
local beat = mp.add_timeout(1, function()
    drawn = mp.get_time()
    ask()
end)
beat:kill()
function ui.hush() beat:kill() end -- a seek begins, or nothing is left to draw: nobody may wait for the display then

-- When the next frame is due. `sent` is when mpv had this one. `busy` is while mpv seeks: then it must not wait for its display.
function ui.next_frame(paused, period, due, now, sent, busy)
    need = math.min(math.max(sent - due, need * (1 - 0.9 * period)), period * 0.75) -- forgets a slow one within some seconds
    if paused then
        beat:kill()
        if busy then
            spent = math.min(sent - now, spent * 1.05 + 0.00001)
            return sent - spent + period + 0.0002
        end
        local at = math.max(drawn + period + 0.00003, sent + 0.0001)
        beat.timeout = math.max(0, at - mp.get_time())
        beat:resume()
        return at + period - need - 0.0005
    end
    if not busy and now - asked > 1 then
        asked = now
        phase = mp.get_property_bool("display-sync-active") and ask() or nil -- else mpv draws with the pictures of the video
    end
    -- from when this frame was due, or every frame would come a little later than the screen
    due = math.max(due + period, now)
    if phase then
        -- Shortly before that moment, so that every picture shows one new step, and a fresh one. A little nearer each time.
        local off = (phase - need - AHEAD - due + period / 2) % period - period / 2
        due = due + clamp(off, -period / 8, period / 8)
    end
    return due
end

-- When the first frame after a rest is due: on the same beat, if it is still known. And from when on it moves, so that it shows a step.
function ui.first_frame(paused, period, due, now, last)
    due, owed = math.max(due, now), 0
    if not paused and phase and now - phase <= 10 then
        local off = (phase - need - AHEAD - due) % period
        if off < period - AHEAD then due = due + off end -- or there is just enough time left
    end
    return due, math.max(last, due - math.max(period, 0.011))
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

-- A plate on its way to another size. That would be a new shape for every picture, and mpv keeps them all. So it is one of
-- wide and tall four times, each with one corner in its place, and cut in the middle at whole pixels.
local function growing(put, S, x, y, w, h, wide, tall, r, a, fill)
    local path = draw.rect(0, 0, wide, tall, r)
    local mx, my = math.floor(x + w / 2), math.floor(y + h / 2)
    for pass = 1, 2 do
        for i = 0, 3 do
            local right, low = i % 2 == 1, i > 1
            local px, py = right and x + w - wide or x, low and y + h - tall or y
            local cut = ("\\clip(%d,%d,%d,%d)"):format(right and mx or -999, low and my or -999, right and 99999 or mx, low and 99999 or my)
            -- the blur hides half a pixel
            if pass == 1 then put(draw.shape(path, { 0, 0, 0 }, a * 0.34, ("\\blur%.1f"):format(5 * S) .. cut, math.floor(px + 0.5), math.floor(py + 0.5)))
            else put(draw.shape(path, fill, a, cut, px, py)) end
        end
    end
end

-- The menu becomes solid before its contents appear. `tall` and `wide` are how large it gets, `most` how large it ever is.
function ui.surface(put, C, S, x, y, w, h, tall, wide, most)
    local a, r = clamp(h / (50 * S), 0, 1), 20 * S
    most = most or tall
    if wide and (w ~= wide or h ~= tall) and w >= 2 * r and h >= 2 * r and w <= 2 * (wide - r) and h <= 2 * (most - r) then
        growing(put, S, x, y, w, h, wide, most, r, a, C.surface)
    else ui.plate(put, S, x, y, w, h, r, a, C.surface) end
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
    put(draw.shape(draw.rect(0, 0, rw, 32 * S, (first or last) and 14 * S or round * S), fill, inside, rows, rx, ry))
    if first ~= last then put(draw.shape(draw.rect(0, 0, rw, 16 * S, round * S), fill, inside, rows, rx, first and ry + 16 * S or ry)) end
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
