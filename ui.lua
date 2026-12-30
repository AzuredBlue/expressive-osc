-- Load once in the calling script. It owns the overlay, timers and input.
local mp = require "mp"
local theme = ...
assert(theme.version == 1)
theme.rest = theme.top
local ui = assert(loadfile(theme.dir .. "/widgets.lua"))(theme)
local draw = ui.draw
local overlay = mp.create_osd_overlay("ass-events")
overlay.z = 54
local top = mp.create_osd_overlay("ass-events")
top.z, top.data = 55, nil
local owner = "user-data/expressive-osc/panel"
local name = mp.get_script_name()
local appear = ui.spring(0, 330, 27, 0.005)
local width, height = ui.spring(0, 330, 27, 0.05), ui.spring(0, 330, 27, 0.05)
local down = ui.spring(0, 260, 24, 0.05) -- moves like the title, which pushes all out of its corner
local paint, alarm, ticker, period, panel
local last = 0
local current, swap
local checked, due, paused = -1, 0
local lines, above, captured
local seeking
local function sought(_, now)
    seeking = now
    if now then ui.hush() end
end
local function put(event) lines[#lines + 1] = event end
-- For the parts that change often: they are sent alone when paint returns true, and the rest stays as it is.
local function put_above(event) above[#above + 1] = event end

-- An empty layer stays: after a removal mpv needs 6 ms to set it up again, in the middle of the motion.
local function update(layer, events, w, h)
    local data = table.concat(events, "\n")
    if data == layer.data and w == layer.res_x and h == layer.res_y then return end
    layer.data, layer.res_x, layer.res_y = data, w, h
    layer:update()
end

local function frame()
    local now = mp.get_time()
    local dt = ui.steps(now - last, period)
    last, ui.moving = now, false
    local p = appear:step(dt)
    if appear.t == 0 and p <= appear.rest then return ui.clear() end
    local w, h = theme.w, theme.h
    if w < 1 or h < 1 then return end
    down.t = panel and theme.rest or theme.message
    if down.x == 0 then down:set(down.t) end
    theme.top = down:step(dt)
    lines, above, draw.font = {}, {}, theme.font
    if not paint(put, theme, w, h, dt, p, math.max(0, math.min(1, p)), put_above) then update(overlay, lines, w, h) end
    if panel then update(top, above, w, h) end
    local sent = mp.get_time()
    due = ui.next_frame(paused, period, due, now, sent, seeking)
    if ui.moving then
        ticker.timeout = math.max(0, due - mp.get_time())
        ticker:resume()
    end
end

ticker = mp.add_timeout(1, frame)
ticker:kill()

function ui.redraw()
    if not paint or ticker:is_enabled() then return end
    local now = mp.get_time()
    if now - checked >= 1 then
        checked = now
        period, paused = ui.period(), mp.get_property_bool("pause")
    end
    due, last = ui.first_frame(paused, period, due, now, last)
    ticker.timeout = math.max(0, due - now)
    ticker:resume()
end

local function changed(_, info)
    if type(info) ~= "table" or info.version ~= 1 then return ui.clear() end
    theme, ui.menu = info, info.menu
    theme.rest = info.top
    ui.redraw()
end

function ui.clear()
    if not paint then return end
    ticker:kill()
    ui.hush()
    if alarm then alarm:kill() alarm = nil end
    mp.unobserve_property(changed)
    mp.unobserve_property(sought)
    update(overlay, {}, overlay.res_x, overlay.res_y)
    if panel then update(top, {}, overlay.res_x, overlay.res_y) end
    if panel then
        local active = mp.get_property_native(owner)
        if active and active.name == name then mp.set_property_native(owner, false) end
    end
    paint, panel, current, swap = nil, nil, nil, nil
    appear:set(0)
    down:set(0)
    if ui.cleared then ui.cleared() end
end

local function show(fn)
    local first = not paint
    paint, appear.t = fn, 1
    if first then
        mp.observe_property("seeking", "bool", sought)
        mp.observe_property("user-data/expressive-osc/ui", "native", changed)
    else ui.redraw() end
end

function ui.panel(fn)
    ui.clear()
    panel, captured = { name = name }, nil
    appear.rest = 0.0006 -- a third of a pixel, the rest of the way was a quarter of all frames
    show(fn)
end

-- Publish only changes of area or mouse capture, never the pointer stream.
function ui.capture(held, areas)
    if not panel or appear.t == 0 then return end
    areas = areas or panel.areas
    if not areas then return end
    local key = tostring(held)
    for _, a in ipairs(areas) do key = ("%s|%.1f,%.1f,%.1f,%.1f"):format(key, a.x0, a.y0, a.x1, a.y1) end
    if key == captured then return end
    captured, panel.areas, panel.held = key, areas, held
    mp.set_property_native(owner, panel)
end

-- Keep the contents in place and reveal them from a point on the left edge. They go behind the clip it returns.
function ui.grow(put, C, S, x, y, w, h, p, anchor)
    local wide = 40 * S + (w - 40 * S) * p
    local top = y + (anchor or 0) * (1 - p)
    local a = ui.surface(put, C, S, x, top, wide, h * p, h, w)
    if p >= 1 or a == 0 then return a, "" end
    return a, ("{\\clip(%.1f,%.1f,%.1f,%.1f)}"):format(x + 6 * S, top + 6 * S, x + wide - 6 * S, top + h * p - 6 * S)
end

function ui.close()
    appear.t = 0
    if panel and panel.areas then mp.set_property_native(owner, false) end
    ui.redraw()
end

function ui.message(text, detail, seconds)
    local next_message = { text = text, detail = detail }
    if alarm then
        alarm:kill()
        local now = mp.get_time()
        if not swap or now - swap >= 0.06 then swap = now end
    else
        ui.clear()
        appear.rest = 0.005
        width:set(0)
        height:set(0)
        current = next_message
    end
    alarm = mp.add_timeout(seconds or 2, ui.close)
    show(function(emit, info, w, h, dt, p, a)
        local S, C = math.min(info.scale, w / 260, h / 300), info.colors
        local function measure(m)
            local extra = m.detail and draw.width(m.detail, 12 * S, 500, true) + 12 * S or 0
            local rows, length = draw.wrap(m.text, 14 * S, 600, math.min(292 * S, w - 112 * S) - extra, 3), 0
            for _, row in ipairs(rows) do length = math.max(length, (draw.width(row, 14 * S, 600))) end
            return length + extra + 32 * S, rows
        end
        local ink = a
        if swap then current, ink, swap = ui.swap(mp.get_time(), swap, current, next_message, a) end
        local needed, rows = measure(current)
        local other, others = measure(next_message)
        width.t, height.t = math.max(needed, other), (22 + 18 * math.max(#rows, #others)) * S
        if width.x == 0 then width:set(width.t) height:set(height.t) end
        local wide, tall = math.max(needed, width:step(dt)), math.max((22 + 18 * #rows) * S, height:step(dt))
        local x, y = (info.beside - (1 - p) * 12) * S, info.top * S
        ui.plate(emit, S, x, y, wide, tall, 20 * S, a, C.surface)
        for i, row in ipairs(rows) do
            emit(draw.text(row, x + 16 * S, y + (2 + 18 * i) * S, 14 * S, C.ink, ink, { an = 4, weight = 600 }))
        end
        if current.detail then
            emit(draw.text(current.detail, x + wide - 16 * S, y + 20 * S, 12 * S, C.dim, ink, { an = 6 }))
        end
    end)
end

mp.register_event("shutdown", ui.clear)
return ui
