-- Load once in the calling script. It owns the overlay, timers and input.
local mp = require "mp"
local theme = ...
assert(theme.version == 1)
local ui = assert(loadfile(theme.dir .. "/widgets.lua"))(theme)
local draw = ui.draw
local overlay = mp.create_osd_overlay("ass-events")
overlay.z = 54
local owner = "user-data/expressive-osc/panel"
local name = mp.get_script_name()
local appear = ui.spring(0, 330, 27, 0.005)
local width = ui.spring(0, 330, 27, 0.05)
local paint, alarm, ticker, last, period, panel
local current, swap
local checked, due, paused = -1, 0
local lines
local function put(event) lines[#lines + 1] = event end

local function frame()
    local now = mp.get_time()
    local dt = math.min(0.034, now - last)
    last, ui.moving = now, false
    local p = appear:step(dt)
    if appear.t == 0 and p <= appear.rest then return ui.clear() end
    local w, h = theme.w, theme.h
    if w < 1 or h < 1 then return end
    lines, draw.font = {}, theme.font
    paint(put, theme, w, h, dt, p, math.max(0, math.min(1, p)))
    local data = table.concat(lines, "\n")
    if data ~= overlay.data or w ~= overlay.res_x or h ~= overlay.res_y then
        overlay.data, overlay.res_x, overlay.res_y = data, w, h
        overlay:update()
    end
    local sent = mp.get_time()
    due = ui.next_frame(paused, period, due, now, sent)
    if ui.moving then
        ticker.timeout = math.max(0, due - sent)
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
    last = now - 0.008
    ticker.timeout = math.max(0, due - now)
    ticker:resume()
end

local function changed(_, info)
    if type(info) ~= "table" or info.version ~= 1 then return ui.clear() end
    theme, ui.menu = info, info.menu
    ui.redraw()
end

function ui.clear()
    if not paint then return end
    ticker:kill()
    if alarm then alarm:kill() alarm = nil end
    mp.unobserve_property(changed)
    overlay:remove()
    if panel then
        local active = mp.get_property_native(owner)
        if active and active.name == name then mp.set_property_native(owner, false) end
    end
    paint, panel, current, swap = nil, nil, nil, nil
    appear:set(0)
end

local function show(fn)
    local first = not paint
    paint, appear.t = fn, 1
    if first then mp.observe_property("user-data/expressive-osc/ui", "native", changed)
    else ui.redraw() end
end

function ui.panel(fn)
    ui.clear()
    panel = { name = name }
    appear.rest = 0.00015
    show(fn)
end

-- Publish only changes of area or mouse capture, never the pointer stream.
function ui.capture(held, areas)
    if not panel or appear.t == 0 then return end
    panel.areas, panel.held = areas or panel.areas, held
    if panel.areas then mp.set_property_native(owner, panel) end
end

-- Keep the contents in place and reveal them from a point on the left edge.
function ui.grow(put, C, S, x, y, w, h, p, anchor)
    local wide = 40 * S + (w - 40 * S) * p
    local top = y + (anchor or 0) * (1 - p)
    local a = ui.surface(put, C, S, x, top, wide, h * p, h)
    if p >= 1 or a == 0 then return put, a end
    local clip = ("{\\clip(%.1f,%.1f,%.1f,%.1f)}"):format(x + 6 * S, top + 6 * S, x + wide - 6 * S, top + h * p - 6 * S)
    return function(event) if event then put(clip .. event) end end, a
end

function ui.close()
    appear.t = 0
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
        current = next_message
    end
    alarm = mp.add_timeout(seconds or 2, ui.close)
    show(function(emit, info, w, h, dt, p, a)
        local S, C = math.min(info.scale, w / 260, h / 300), info.colors
        local function measure(m)
            local extra = m.detail and draw.width(m.detail, 12 * S, 500, true) + 12 * S or 0
            local label, length = draw.fit(m.text, 14 * S, 600, math.min(292 * S, w - 112 * S) - extra)
            return length + extra + 32 * S, label
        end
        local ink = a
        if swap then current, ink, swap = ui.swap(mp.get_time(), swap, current, next_message, a) end
        local needed, label = measure(current)
        width.t = current == next_message and needed or math.max(needed, (measure(next_message)))
        if width.x == 0 then width:set(width.t) end
        local wide = math.max(needed, width:step(dt))
        local x, y = (info.left - (1 - p) * 12) * S, info.message * S
        ui.plate(emit, S, x, y, wide, 40 * S, 20 * S, a, C.surface)
        emit(draw.text(label, x + 16 * S, y + 20 * S, 14 * S, C.ink, ink, { an = 4, weight = 600 }))
        if current.detail then
            emit(draw.text(current.detail, x + wide - 16 * S, y + 20 * S, 12 * S, C.dim, ink, { an = 6 }))
        end
    end)
end

mp.register_event("shutdown", ui.clear)
return ui
