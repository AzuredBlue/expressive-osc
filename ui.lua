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
local paint, alarm, ticker, last, period
local checked, due = -1, 0
local lines
local function put(event) lines[#lines + 1] = event end

local function frame()
    local now = mp.get_time()
    local dt = math.min(0.034, now - last)
    last, ui.moving = now, false
    local p = appear:step(dt)
    if appear.t == 0 and p <= 0.005 then return ui.clear() end
    local w, h = theme.w, theme.h
    if w < 1 or h < 1 then return end
    lines, draw.font = {}, theme.font
    paint(put, theme, w, h, dt, p, math.max(0, math.min(1, p)))
    local data = table.concat(lines, "\n")
    if data ~= overlay.data or w ~= overlay.res_x or h ~= overlay.res_y then
        overlay.data, overlay.res_x, overlay.res_y = data, w, h
        overlay:update()
    end
    due = now + period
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
        period = ui.period() + (mp.get_property_bool("pause") and 0.0002 or 0)
    end
    last = now - 0.008
    ticker.timeout = math.max(0, due - now)
    ticker:resume()
end

local function changed(_, info)
    if type(info) ~= "table" or info.version ~= 1 then return ui.clear() end
    theme = info
    ui.redraw()
end

function ui.clear()
    if not paint then return end
    ticker:kill()
    if alarm then alarm:kill() alarm = nil end
    mp.unobserve_property(changed)
    overlay:remove()
    if mp.get_property_native(owner) == name then mp.set_property_native(owner, false) end
    paint = nil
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
    mp.set_property_native(owner, name)
    show(fn)
end

function ui.close()
    appear.t = 0
    ui.redraw()
end

function ui.message(text, detail, seconds)
    if alarm then
        alarm:kill()
    else
        ui.clear()
        width:set(0)
    end
    alarm = mp.add_timeout(seconds or 2, ui.close)
    show(function(emit, info, w, h, dt, p, a)
        local S, C = math.min(info.scale, w / 260, h / 300), info.colors
        local extra = detail and draw.width(detail, 12 * S, 500, true) + 12 * S or 0
        local label, length = draw.fit(text, 14 * S, 600, math.min(292 * S, w - 112 * S) - extra)
        width.t = length + extra + 32 * S
        if width.x == 0 then width:set(width.t) end
        local wide = width:step(dt)
        local x, y = (info.left - (1 - p) * 12) * S, info.message * S
        ui.plate(emit, S, x, y, wide, 40 * S, 20 * S, a, C.surface)
        local clip = ("\\clip(%d,0,%d,%d)"):format(x + 10 * S, x + wide - 10 * S - extra, h)
        emit(draw.text(label, x + 16 * S, y + 20 * S, 14 * S, C.ink, a, { an = 4, weight = 600, extra = clip }))
        if detail then
            emit(draw.text(detail, x + wide - 16 * S, y + 20 * S, 12 * S, C.dim, a, { an = 6 }))
        end
    end)
end

mp.register_event("shutdown", ui.clear)
return ui
