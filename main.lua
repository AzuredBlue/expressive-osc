-- expressive-osc: Material 3 Expressive controls for mpv, in the accent color of the desktop.
-- Settings are in script-opts/expressive-osc.conf.

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local config = require "config"
local color = require "color"
local accent = require "accent"
local ui = require "widgets"
local draw = ui.draw
local items = require "items"

local c, C                 -- the config, and the palette
local state = {}           -- observed properties
local S, W, H, HIDPI = 1, 0, 0, 1
local wake, ticker

local function clamp(x, a, b) return math.max(a, math.min(b, x)) end
local function lerp(a, b, t) return a + (b - a) * t end
-- mpv keeps the picture of every shape it has drawn, and has it already when a size comes back. So on its way a size goes in
-- quarters of a pixel: each edge moves by an eighth, which is as fine as libass places anything.
local function quarter(v, moving) return moving and math.floor(v * 4 + 0.5) / 4 or v end
local function value(v) if type(v) == "function" then return v() end return v end

-- Springs --------------------------------------------------------------------

local unpack = unpack or table.unpack

local spring, PX = ui.spring, 0.05

-- Layout ---------------------------------------------------------------------

local pieces, timeline = {}, nil
local last_row = false -- whether the timeline is below the buttons
-- The first of these goes first when the window is too narrow.
local DROP = {
    "button", "loop-playlist", "loop-file", "shuffle", "duration", "chapter", "video", "quality", "remaining", "playlist",
    "audio", "menu", "previous", "elapsed", "next", "subtitles", "fullscreen", "play",
}
local TEXT = 13

local function new_segment(name, group, height)
    local item = items.all[name]
    local seg = {
        name = name, item = item, group = group, height = height, width = 0,
        w = spring(0, nil, nil, PX), l = spring(4, nil, nil, PX), r = spring(4, nil, nil, PX), scale = spring(1, 312, 28), turn = spring(0, 300, 30), tint = 0,
    }
    seg.springs = { seg.w, seg.l, seg.r, seg.scale, seg.turn }
    return seg
end

local function icon_of(item) return value(item.icon) end

local function set_width(seg)
    local item, text = seg.item, seg.item.text and seg.item.text() or ""
    if item.play then seg.width = 48
    elseif item.title then
        local count = draw.width(item.count(), TEXT * S, 600) / S
        seg.width = draw.width(text, TEXT * S, 600) / S + (count > 0 and count + 32 or 16)
    elseif text ~= "" then
        seg.width = draw.width(text, TEXT * S, 500) / S + (item.icon and 49 or 26)
    else
        seg.width = seg.height == 28 and 36 or 42
    end
end

local function build()
    pieces, timeline, last_row = {}, nil, false
    items.all_buttons(c.buttons)
    for _, place in ipairs(config.PLACES) do
        local zone, side = place:match("^(%a+)%-(%a+)$")
        local function piece() return { zone = zone, side = side, segs = {}, p = spring(0, zone == "top" and 260 or 240, zone == "top" and 24 or 31) } end
        local all = zone == "top" and piece()
        for g, group in ipairs(c[place]) do
            local one = all or piece()
            for _, name in ipairs(group) do
                one.segs[#one.segs + 1] = new_segment(name, g, zone == "top" and 28 or 32)
                one.clock = one.clock or name == "elapsed" or name == "remaining"
            end
            if not all then pieces[#pieces + 1] = one end
        end
        if all and #all.segs > 0 then pieces[#pieces + 1] = all end
    end
    if c.timeline ~= "no" then
        last_row = c.timeline == "bottom"
        timeline = { zone = c.timeline == "top" and "top" or "bottom", timeline = true, segs = {}, p = spring(0, 240, 31), swell = {} }
        pieces[#pieces + 1] = timeline
    end
end

-- The segments of a piece that are on screen now.
local function visible(piece)
    -- Only a layout change or dropping a segment changes the group boundaries.
    if piece.list then return piece.list end
    local list = {}
    for _, seg in ipairs(piece.segs) do
        if not seg.dropped and (not seg.item.when or seg.item.when()) then list[#list + 1] = seg end
    end
    for i, seg in ipairs(list) do
        seg.first = i == 1 or list[i - 1].group ~= seg.group
        seg.last = i == #list or list[i + 1].group ~= seg.group
        seg.gap = i == 1 and 0 or seg.first and 9 or 3
        if not seg.placed then
            seg.placed = true
            seg.l:set(seg.first and seg.height / 2 or 4)
            seg.r:set(seg.last and seg.height / 2 or 4)
        end
    end
    piece.list = list
    return list
end

local function width_of(list, target)
    local w = 0
    for _, seg in ipairs(list) do w = w + seg.gap + (target and seg.width or seg.w.x) end
    return w
end

local has_row = false

-- Drops the least needed items until the bottom row fits, and shortens the title.
local function fit()
    local row = {}
    for _, piece in ipairs(pieces) do
        piece.list = nil
        for _, seg in ipairs(piece.segs) do
            seg.dropped = nil
            if not seg.item.when or seg.item.when() then set_width(seg) end
        end
        if piece.zone == "bottom" and not piece.timeline then row[#row + 1] = piece end
    end
    local function needed()
        local side = { left = 0, center = 0, right = 0 }
        for _, piece in ipairs(row) do
            local list = visible(piece)
            if #list > 0 then side[piece.side] = side[piece.side] + width_of(list, true) + 16 end
        end
        if side.center > 0 then return 2 * math.max(side.left, side.right) + side.center end
        return side.left + side.right
    end
    local room, need = W / S - 24, needed()
    for _, name in ipairs(DROP) do
        if need <= room then break end
        for _, piece in ipairs(row) do
            for _, seg in ipairs(piece.segs) do
                if need <= room then break end
                if seg.name == name or name == "button" and seg.name:match("^button%-") then
                    seg.dropped, piece.list = true, nil
                    need = needed()
                end
            end
        end
    end
    has_row = false
    for _, piece in ipairs(row) do has_row = has_row or #visible(piece) > 0 end

    local others, titled = 0, nil
    for _, piece in ipairs(pieces) do
        if piece.zone == "top" and not piece.timeline then
            for _, seg in ipairs(visible(piece)) do
                if seg.item.title then titled = seg else others = others + seg.width + seg.gap end
            end
            others = others + 12 + 32
        end
    end
    if titled then titled.width = math.min(titled.width, math.max(60, W / S - others)) end

    for _, piece in ipairs(pieces) do
        for _, seg in ipairs(piece.segs) do if seg.w.t == 0 or seg.item.title then seg.w:set(seg.width) end end
    end
end

-- Distances from the bottom and the top edge, to stay clear of the controls.
local function below()
    if not timeline or timeline.zone == "top" then return has_row and 60 or 16 end
    return (has_row and 104 or 56) - (last_row and 4 or 0)
end
local function above() return timeline and timeline.zone == "top" and 96 or 52 end

-- Where a piece rests: x, y, width, height.
local function place(piece, animated)
    if piece.timeline then
        local up = last_row and 8 or has_row and 60 or 12
        return 12 * S, piece.zone == "top" and 50 * S or H - (up + 36) * S, W - 24 * S, 36 * S
    end
    local list = visible(piece)
    if #list == 0 then return end
    local top = piece.zone == "top"
    local w = (width_of(list, not animated) + (top and 12 or 8)) * S
    local h = 40 * S
    if top then
        return piece.side == "left" and 0 or piece.side == "right" and W - w or (W - w) / 2, 0, w, h
    end
    -- groups of one side stand next to each other
    local before, total, seen = 0, 0, false
    for _, other in ipairs(pieces) do
        if other.zone == "bottom" and other.side == piece.side and not other.timeline then
            local l = visible(other)
            if #l > 0 then
                if other == piece then seen = true end
                local width = (width_of(l, not animated) + 16) * S
                if not seen then before = before + width end
                total = total + width
            end
        end
    end
    total = total - 8 * S
    local x = piece.side == "left" and 12 * S or piece.side == "right" and W - 12 * S - total or (W - total) / 2
    return x + before, H - (last_row and 92 or 52) * S, w, h
end

-- Playback -------------------------------------------------------------------

local chapters = {} -- { from, to, title, kind }

local KINDS = {
    { "opening", "^op%f[%A]", " op$", "^opening", "^オープニング", loose = "^intro$" },
    { "ending", "^ed%f[%A]", " ed$", "^ending", "^エンディング", loose = "^outro$" },
}
local function kind_of(title)
    title = title:lower()
    for _, names in ipairs(KINDS) do
        for i = 2, #names do if title:find(names[i]) then return names[1] end end
        if title:find(names.loose) then return names[1], true end
    end
end

local function update_chapters()
    chapters = {}
    local sure = {}
    local list, duration = state["chapter-list"] or {}, state.duration
    if not duration then return end
    if not list[1] or list[1].time > 0.5 then chapters[1] = { from = 0, title = "" } end
    for i, chapter in ipairs(list) do
        local title = chapter.title or ""
        if chapter.time < duration then
            local kind, loose = kind_of(title)
            if kind and not loose then sure[kind] = true end
            chapters[#chapters + 1] = { from = math.max(0, chapter.time), title = title ~= "" and title or "Chapter " .. i, kind = kind, loose = loose }
        end
    end
    for i, chapter in ipairs(chapters) do
        chapter.to = chapters[i + 1] and chapters[i + 1].from or duration
        if chapter.loose and sure[chapter.kind] then chapter.kind = nil end -- an intro before the opening is only a scene
    end
end

local function chapter_at(t)
    for i = #chapters, 1, -1 do if t >= chapters[i].from then return chapters[i] end end
    return chapters[1]
end
items.chapter_name = function(t)
    local chapter = chapter_at(t)
    return chapter and chapter.title or ""
end

local seek = { busy = false }
-- `fast` stops at the nearest keyframe: nearly free, for while the pointer moves.
-- mpv itself shows a picture of every seek before it starts the next one.
local function seek_to(t, fast)
    state.time = t
    seek.busy, seek.fast, seek.at = true, fast, mp.get_time()
    ui.hush()
    mp.commandv("seek", t, fast and "absolute+keyframes" or "absolute+exact")
    seek.timer:kill()
    seek.timer:resume()
end
local function seek_done()
    seek.busy = false
    seek.timer:kill()
    wake()
end

-- Paused while the timeline is dragged: starting sound and playback again after every step costs half the pictures.
local function set_pause(paused)
    if state.pause == paused then return end
    state.pause, seek.touched = paused, mp.get_time() -- known at once, and without a pulse
    mp.set_property_bool("pause", paused)
end
local function start_drag()
    seek.paused, seek.moved = state.pause, mp.get_time()
    seek.started = seek.moved
    set_pause(true)
end
local function stop_drag()
    if seek.paused == false then set_pause(false) end
    seek.paused = nil
end

seek.timer = mp.add_timeout(1, seek_done) -- in case it never arrives
seek.timer:kill()
mp.register_event("playback-restart", seek_done)

-- Skip button ----------------------------------------------------------------

local skip = { p = spring(0, 360, 28), w = spring(0), press = spring(1), round = spring(4, nil, nil, PX), tint = spring(0, 500, 44), a = 0, since = 0 }

local function capital(text) return (text:gsub("^%l", string.upper)) end

-- mpv-oped knows its sections better than their chapters do, so it goes first.
local function skip_section()
    local section = state["user-data/mpv-oped/section"]
    local function over(stop) return state.time and stop - state.time < 1 end
    if type(section) == "table" and section.stop then
        if over(section.stop) then return end
        if not c.skip[section.kind == "op" and "opening" or "ending"] then return end
        return { label = capital(section.label:lower()), to = section.stop, oped = true }
    end
    local chapter = state.time and chapter_at(state.time)
    if chapter and chapter.kind and c.skip[chapter.kind] and not over(chapter.to) then
        return { label = "Skip " .. chapter.kind, to = chapter.to }
    end
end

local function do_skip()
    local section = skip.section
    if not section then return end
    skip.done, skip.clicked = true, mp.get_time() -- it leaves right away, not when the picture arrives
    if section.oped then mp.commandv("script-binding", "mpv_oped/skip")
    elseif section.to < state.duration - 0.5 then seek_to(section.to)
    else items.go(1) end
end

-- Pointer and menu -----------------------------------------------------------

local mouse                -- { x, y } while the pointer is in the window
local hits = {}            -- what can be clicked, the topmost last
local hover, pressed       -- entries of hits
local held, drag = false, false -- whether the button is down, and on the timeline
local tip = { p = spring(0, 360, 32), since = 0 }
local picture = { file = nil, w = 0, h = 0 } -- of the preview
local thumb = { p = spring(0, 300, 32), tall = spring(0, 300, 32), up = spring(0, nil, nil, 0.2), info = nil }
local head = spring(0, 520, 42)
-- Where the playhead belongs. mpv only knows the time of the last picture, and in a clip of some seconds the playhead would
-- jump by 30 pixels with each. So this runs on in between, and keeps to the video a little with every step.
local run = { time = 0, at = 0, last = 0 }
function run.on(now, busy)
    local time, speed, passed = state.time or 0, state.speed or 1, now - run.last
    local new = time ~= run.raw
    run.last = now
    if new then run.raw, run.at = time, now end
    local off = time + math.min(now - run.at, 0.25) * speed - run.time - passed * speed
    if busy or not state.pause and math.abs(off) > 0.1 * speed or state.pause and (new or math.abs(time - run.time) > 0.1 * speed) then run.time = time
    elseif not state.pause then run.time = run.time + passed * speed + off * 0.1 end
end
local jump = { step = 0, stop = 0, open = spring(0), w = spring(0, nil, nil, PX), a = 0 } -- the seconds of a seek with keys, in the playhead
local grab = spring(0, nil, nil, 0.04) -- two pixels: do not draw on for less than can be seen
local wave = { at = 0, phase = 0, front = 0, energy = 0 }
local volume = { a = 0, p = spring(0), level = spring(0, 900, 52), stop = 0 }
local menu = { h = spring(0, 330, 27, PX), w = spring(0, 330, 27, PX), x = spring(0, 330, 27, PX), scroll = spring(0, 420, 40), query = "" }

local function menu_filter()
    menu.rows = {}
    local wanted = menu.query:lower()
    for _, row in ipairs(menu.data.list) do
        local at = wanted == "" and 0 or row.text:lower():find(wanted, 1, true)
        if at then menu.rows[#menu.rows + 1] = row end
    end
    menu.at = clamp(menu.at or 1, 1, math.max(1, #menu.rows))
end

local function menu_size()
    local width = math.min((menu.data.wide or 290) * S, W - 24 * S)
    local room = H - (menu.up and below() or above()) * S - 12 * S - 50 * S
    local fits = math.max(1, math.floor((room + 3 * S) / (35 * S)))
    local shown = math.min(math.max(1, #menu.rows), fits, 8)
    return width, 44 * S + (shown * 35 - 3) * S + 6 * S, shown
end

local function menu_reveal()
    local _, _, shown = menu_size()
    local top = menu.scroll.t
    if menu.at - 1 < top then top = menu.at - 1 elseif menu.at > top + shown then top = menu.at - shown end
    menu.scroll.t = clamp(top, 0, math.max(0, #menu.rows - shown))
end

local panel, publish
local covered = false -- something is in the top left corner, so messages and panels of scripts go below it
local on_panel = false -- the pointer is
local menu_keys = {}
local function close_menu()
    if not menu.open then return end
    menu.open = false
    if not menu.up or panel then publish() end
    for name in pairs(menu_keys) do mp.remove_key_binding(name) end
    menu_keys = {}
    wake()
end

local function choose(row)
    close_menu()
    if row then row.act() end
end

local function open_menu(name, seg)
    if menu.open and menu.name == name then return close_menu() end
    local data = items.menus[name]()
    if not seg then -- from another menu: where that one was
        seg = menu.seg
        for _, piece in ipairs(pieces) do
            for _, other in ipairs(visible(piece)) do if other.name == name or other.item.menu == name then seg = other end end
        end
    end
    if panel and seg and seg.height == 28 then return end
    close_menu()
    local x = seg and seg.x0 or W / 2
    if menu.h.x < 4 then
        menu.w:set(seg and seg.x1 and seg.x1 - seg.x0 or 40 * S)
        menu.h:set(0)
        menu.x:set(x)
    end
    menu.open, menu.name, menu.data, menu.seg, menu.query = true, name, data, seg, ""
    menu.up = not seg or seg.height == 32
    menu.away = false -- someone looks at other rows, with keys or the wheel. A pointer that hovers does not count
    menu.at = 1
    for i, row in ipairs(data.list) do if row.chosen then menu.at = i end end
    menu_filter()
    menu.scroll:set(0)
    menu_reveal()
    menu.scroll:set(menu.scroll.t)
    if not menu.up or panel then publish() end

    local function key(keys, id, act, options)
        id = "expressive-" .. id
        menu_keys[id] = true
        mp.add_forced_key_binding(keys, id, function(event)
            act(event)
            wake()
        end, options)
    end
    local function step(by) return function()
        menu.away = true
        if #menu.rows > 0 then menu.at = (menu.at - 1 + by) % #menu.rows + 1 menu_reveal() end
    end end
    local function scroll(by) return function()
        local _, _, shown = menu_size()
        menu.away = true
        menu.scroll.t = clamp(menu.scroll.t + by, 0, math.max(0, #menu.rows - shown))
    end end
    local repeats = { repeatable = true }
    key("ESC", "esc", close_menu)
    key("ENTER", "enter", function() choose(menu.rows[menu.at]) end)
    key("KP_ENTER", "kp-enter", function() choose(menu.rows[menu.at]) end)
    key("UP", "up", step(-1), repeats)
    key("DOWN", "down", step(1), repeats)
    key("WHEEL_UP", "wheel-up", scroll(-1), repeats)
    key("WHEEL_DOWN", "wheel-down", scroll(1), repeats)
    local function edited()
        menu.at, menu.away = 1, true
        menu.scroll:set(0)
        menu_filter()
    end
    key("BS", "backspace", function()
        menu.query = menu.query:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
        edited()
    end, repeats)
    key("ANY_UNICODE", "text", function(event)
        if event.event ~= "up" and event.key_text and event.key_text ~= "" then
            menu.query = menu.query .. event.key_text
            edited()
        end
    end, { repeatable = true, complex = true })
    wake()
end

local function in_hit(hit, m) return m and m.x >= hit.x0 and m.x < hit.x1 and m.y >= hit.y0 and m.y < hit.y1 end

local function find_hit()
    if not mouse then return end
    for i = #hits, 1, -1 do if in_hit(hits[i], mouse) then return hits[i] end end
end

local function same(a, b) return a and b and a.id == b.id end

local function timeline_time(x)
    return clamp((x - 22 * S) / (W - 44 * S), 0, 1) * (state.duration or 0)
end

-- Right when the pointer moves, not with the next picture of the controls.
local function drag_to(t)
    local now, from = mp.get_time(), seek.from
    if math.abs(t - state.time) <= 0.02 then return end
    -- seconds of video per second, against where the pointer was a tenth of a second ago
    local speed = math.abs(t - from.t) / clamp(now - from.now, 0.05, 0.2)
    if now - from.now > 0.1 then seek.from = { t = t, now = now } end
    seek.moved = now
    if speed > 30 then seek.raced = now end
    seek_to(t, now - (seek.raced or 0) < 0.12) -- slowly, every single frame can be shown. Not just for turning around
end

local buttons_bound, wheel_bound = false, false

-- A finger does not rest where it was, as a mouse does: some seconds after a tap there is no pointer.
local finger = { on = false, down = false, lifted = 0 }
finger.timer = mp.add_timeout(3, function()
    mouse = nil
    wake()
end)
finger.timer:kill()

local pointer
local function on_down()
    pointer(nil, mp.get_property_native("mouse-pos")) -- of a finger, the press arrives before the position
    held = true
    local hit = find_hit()
    if menu.open and not (hit and (hit.menu or hit.seg and hit.seg.item.menu)) then
        close_menu() -- and nothing else
        pressed = { id = "none" }
    elseif hit and hit.drag then
        mp.command("begin-vo-dragging")
    elseif hit then
        pressed = hit
        pressed.x, pressed.y = mouse.x, mouse.y
        volume.drag = hit.slide
        if hit.timeline then
            drag, jump.stop = true, 0
            start_drag()
            seek_to(timeline_time(mouse.x), true)
            seek.from = { t = state.time, now = seek.moved }
        end
    end
    wake()
end
local function on_up()
    if not held then on_down() end -- a remote key press is only an up
    local hit = find_hit()
    if drag then
        if seek.fast then seek_to(state.time) end
        stop_drag()
    end
    if pressed and same(hit, pressed) and hit.act then hit.act() end
    held, pressed, drag, volume.drag = false, nil, false, nil
    wake()
end
-- With an area of its own, because mpv moves the window instead when a plain binding is held.
mp.set_key_bindings({ { "mbtn_left", on_up, on_down }, { "mbtn_left_dbl", "ignore" } }, "expressive-click", "force")

local function bind()
    local wanted = menu.open and (not panel or mouse ~= nil) or drag or pressed ~= nil or hover ~= nil
        or finger.on and mouse ~= nil and #hits > 0 -- it comes to a button without being seen on its way
    if wanted ~= buttons_bound then
        buttons_bound = wanted
        if wanted then
            mp.set_mouse_area(0, 0, W, H, "expressive-click")
            mp.enable_key_bindings("expressive-click")
        else
            mp.disable_key_bindings("expressive-click")
        end
    end
    local wheel = not menu.open and hover ~= nil and hover.timeline == true
    if wheel ~= wheel_bound then
        wheel_bound = wheel
        if wheel then
            local function by(step) return function()
                if state.duration then seek_to(clamp((state.time or 0) + step, 0, state.duration - 0.1)) end
                wake()
            end end
            mp.add_forced_key_binding("WHEEL_UP", "expressive-seek-up", by(5), { repeatable = true })
            mp.add_forced_key_binding("WHEEL_DOWN", "expressive-seek-down", by(-5), { repeatable = true })
        else
            mp.remove_key_binding("expressive-seek-up")
            mp.remove_key_binding("expressive-seek-down")
        end
    end
end

-- Drawing --------------------------------------------------------------------

local function layer(z)
    return { data = "", z = z }
end

-- Sending a layer costs by its length, so what moves alone has one of its own: the preview and
-- its plate move without the buttons, a wave without both.
local controls, plates, track, cards = layer(50), layer(51), layer(52), layer(53)
local out = {}
local function put(event) if event then out[#out + 1] = event end end

-- mpv draws again after every command, which halves the rate while it is paused. So all that
-- changes in a frame goes out as one list.
local batch, filled = {}, 0 -- pieces, joined only once, in a table that does not have to grow again
local function add(piece) filled = filled + 1 batch[filled] = piece end
local function send(...)
    add("raw no-osd")
    for i = 1, select("#", ...) do
        -- mpv looks for the end of the second kind of quote 20 times slower
        local text = tostring((select(i, ...)))
        local plain = not text:find("'", 1, true)
        add(plain and " '" or " `\1")
        add(text)
        add(plain and "'" or "\1`")
    end
    add(";")
end
local function flush()
    if filled == 0 then return end
    -- Within a list mpv does not know who sends, so a single command would make a second layer.
    add("ignore")
    mp.command(table.concat(batch, "", 1, filled))
    filled = 0
    return true
end

-- An empty layer stays: after a removal mpv needs 6 ms to set it up again.
local function show(overlay, first, last)
    local data = table.concat(out, "\n", first, last)
    if data == overlay.data and W == overlay.res_x and H == overlay.res_y then return end
    overlay.res_x, overlay.res_y, overlay.data = W, H, data
    send("osd-overlay", overlay.z, "ass-events", data, W, H, overlay.z)
end

local function plate(x, y, w, h, l, a, fill, r)
    ui.plate(put, S, x, y, w, h, l, a, fill or C.surface, r)
end

-- The two bars of the pause sign, which are also the two halves of the play sign. f goes from 0, bars, to 1.
local function play_sign(cx, cy, s, f)
    local function at(x, y, r) return { cx + x * s, cy + y * s, r * s } end
    local function half(x0, x1, y0, y1, r0, r1) return draw.rounded({ at(x0, -y0, r0), at(x1, -y1, r1), at(x1, y1, r1), at(x0, y0, r0) }) end
    local f1 = clamp(f, 0, 1)
    return half(lerp(-5.5, -5, f), lerp(-1.8, 1, f), lerp(6.5, 7, f), lerp(6.5, 3.6, f), 1.4, lerp(1.4, 0.01, f1))
        .. half(lerp(1.8, 0.7, f), lerp(5.5, 7, f), lerp(6.5, 3.77, f), lerp(6.5, 0.9, f), lerp(1.4, 0.01, f1), lerp(1.4, 0.8, f1))
end

local function draw_segments(list, x, y, dt, a, now)
    local down
    for _, seg in ipairs(list) do if pressed and pressed.seg == seg and same(hover, pressed) or (seg.kick or 0) > now then down = seg end end
    local mates = -1
    if down then for _, seg in ipairs(list) do if seg.group == down.group then mates = mates + 1 end end end
    for _, seg in ipairs(list) do
        local item, full = seg.item, seg.height / 2
        local info, off = value(item.info), item.off and item.off()
        local over = not info and not off and hover ~= nil and hover.seg == seg and not (menu.open and not item.menu)
        local on, open = item.on and item.on(), menu.open and menu.seg == seg
        -- the pressed segment takes 8, the others of its group give them
        local w = seg.width
        if down and down.item.quiet then -- a clock holds still
        elseif down == seg then w = w + 8 elseif down and seg.group == down.group and mates > 0 then w = w - 8 / mates end
        seg.w.t = w
        local inner = down == seg and 8 or (over or on or open) and full or 4
        local outer = down == seg and 8 or full
        seg.l.t, seg.r.t = seg.first and outer or inner, seg.last and outer or inner
        if item.play then
            local paused = state.pause
            if seek.paused ~= nil then paused = seek.paused end -- not for the pause while dragging
            seg.fold = seg.fold or spring(paused and 1 or 0, nil, nil, 0.01)
            seg.fold.t = paused and 1 or 0
            seg.fold:step(dt)
            if paused and down ~= seg then seg.l.t, seg.r.t = 10, 10 end -- round while it plays, calm when it does not
        end
        seg.scale.t = down == seg and 0.9 or over and 1.12 or 1
        seg.turn.t = item.danger and over and math.pi / 2 or 0
        for _, s in ipairs(seg.springs) do s:step(dt) end
        local tint = down == seg and 1.2 or (over or on) and 1 or 0
        if math.abs(tint - seg.tint) > 0.01 then
            seg.tint = lerp(seg.tint, tint, 1 - math.exp(-dt * 28))
            ui.moving = true
        else seg.tint = tint end

        x = x + seg.gap * S
        local sw, sh = seg.w.x * S, seg.height * S
        seg.x0, seg.x1, seg.y0 = x, x + sw, y
        local fill, ink = color.mix(C.tone, C.hover, seg.tint), C.ink
        if item.title then fill = color.mix(C.surface, C.hover, math.min(1, seg.tint)) elseif info then fill = C.box end
        if item.quiet then
            local t = math.min(1, seg.tint)
            fill, ink = color.mix(C.box, C.hover, t), color.mix(C.dim, C.ink, t)
        end
        if open or item.play then fill, ink = item.play and color.mix(C.primary, C.ink, 0.45 * math.min(1, seg.tint)) or C.primary, C.on_primary
        elseif item.danger then fill, ink = color.mix(C.tone, C.danger, math.min(1, seg.tint)), color.mix(C.ink, C.surface, math.min(1, seg.tint)) end
        if not item.title or open or seg.tint > 0 then put(draw.shape(draw.rect(x, y, sw, sh, seg.l.x * S, seg.r.x * S), fill, a)) end

        local icon, text = icon_of(item), item.text and item.text() or ""
        local cx, cy = x + sw / 2, y + sh / 2
        if item.play then put(draw.shape(play_sign(cx, cy, S * (1 + (seg.scale.x - 1) * 0.6), seg.fold.x), ink, a))
        elseif item.title then
            local count, left = item.count(), x + 8 * S
            if count ~= "" then
                left = left + 4 * S
                put(draw.text(count, left, cy, TEXT * S, open and ink or C.dim, a, { an = 4, weight = 600 }))
                left = left + draw.width(count, TEXT * S, 600) + 8 * S
            end
            local short = draw.fit(text, TEXT * S, 600, x + sw - left - (count ~= "" and 12 or 8) * S + 1)
            put(draw.text(short, left, cy, TEXT * S, ink, a, { an = 4, weight = 600 }))
        elseif icon and text ~= "" then
            local tw = draw.width(text, TEXT * S)
            local left = cx - (tw + 29 * S) / 2
            put(draw.icon(icon, left + 12 * S, cy, S * (1 + (seg.scale.x - 1) * 0.4), 0, ink, a))
            put(draw.text(text, left + 29 * S, cy, TEXT * S, ink, a, { an = 4 }))
        elseif icon then
            put(draw.icon(icon, cx, cy, S * seg.scale.x * (seg.height == 28 and 0.92 or 1), seg.turn.x, ink, off and a * 0.38 or a))
        else
            local face, shown = item.face and item.face(), a
            if face ~= seg.face then
                if seg.face ~= nil then seg.swap, seg.before = now, seg.now end
                seg.face = face
            end
            seg.now = text
            if seg.swap then text, shown, seg.swap = ui.swap(now, seg.swap, seg.before, text, a) end
            put(draw.text(text, cx, cy, TEXT * S, ink, shown))
        end
        x = x + sw
    end
end

local function add_hit(x0, y0, x1, y1, hit)
    hit.x0, hit.y0, hit.x1, hit.y1 = x0, y0, x1, y1
    hits[#hits + 1] = hit
end

local function segment_hits(piece, list, x, y, w, h)
    local top = piece.zone == "top"
    add_hit(x, y, x + w, y + h, { id = piece, drag = true })
    for i, seg in ipairs(list) do
        if not value(seg.item.info) and not (seg.item.off and seg.item.off()) then
            -- up to the edges of the piece, so that the very corner of the screen closes the window
            local x0 = i == 1 and x or seg.x0 - seg.gap / 2 * S
            local x1 = i == #list and x + w or seg.x1 + 1.5 * S
            seg.act = seg.act or function()
                if seg.item.menu then open_menu(seg.item.menu == true and seg.name or seg.item.menu, seg) else
                    close_menu()
                    if seg.item.play then
                        if mp.get_property_bool("eof-reached") then seek_to(0) end
                        set_pause(not state.pause) -- without the sign in the middle: the button shows it
                    else seg.item.act() end
                end
            end
            add_hit(x0, top and 0 or y, x1, y + h, { id = seg.name, seg = seg, act = seg.act })
        end
    end
end

local function draw_piece(piece, dt, now)
    local p = piece.p.x
    if p <= 0.004 then return end
    local list = visible(piece)
    local x, y, w, h = place(piece, true)
    if not x then return end
    if piece.zone == "top" then
        draw.down = draw.eighth(-(1 - math.min(p, 1.12)) * 60 * S)
        local a = clamp(p * 8, 0, 1)
        draw.edge_height = h
        -- the plate keeps the shape of the button in its corner, also when that is pressed
        local corner = piece.side == "right" and list[1].l.x or list[#list].r.x
        local path = draw.edge(x, x + w, y + h, (corner + 6) * S, 16 * S, piece.side == "left", piece.side == "right", W)
        put(draw.shadow(path, a, 5 * S, nil, draw.hole(x, 0, w, h + draw.down, (corner + 6) * S)))
        put(draw.shape(path, C.surface, a))
        draw_segments(list, x + 6 * S, y + 6 * S, dt, a, now)
    else
        local a = clamp(p, 0, 1)
        draw.down = draw.eighth((1 - a) * 12 * S)
        plate(x, y, w, h, (list[1].l.x + 4) * S, a, nil, (list[#list].r.x + 4) * S)
        draw_segments(list, x + 4 * S, y + 4 * S, dt, a, now)
    end
    y = y + draw.down
    draw.down = 0
    if p > 0.3 then segment_hits(piece, list, x, y, w, h) end
end

-- The same few hundred heights recur along the wave.
local coords, count = {}, 0
local function coord(x)
    local i = math.floor(x * draw.fine + 0.5)
    local text = coords[i]
    if not text then
        if count > 8192 then coords, count = {}, 0 end
        text = ("%d"):format(i)
        coords[i], count = text, count + 1
    end
    return text
end

local xs, points = {}, {}

-- The played part of a chapter, along the wave.
local function wavy(x, y, w, h, l, r, f)
    if w < 0.8 then return "" end
    local most = math.min(w, h) / 2
    l, r = clamp(l, 0.01, most), clamp(r, 0.01, most)
    local n, last, middle = 0, x + w, y + h / 2
    for i = 0, 6 do n = n + 1 xs[n] = x + l * (1 - math.cos(i / 6 * math.pi / 2)) end
    local at = x + l + 3 * S
    while at < last - r - 1 do n = n + 1 xs[n] = at at = at + 3 * S end
    for i = 6, 0, -1 do n = n + 1 xs[n] = last - r * (1 - math.cos(i / 6 * math.pi / 2)) end
    for i = 1, n do
        local px = xs[i]
        local inset = 0
        if px - x < l then inset = l - math.sqrt(math.max(0, l * l - (l - px + x) ^ 2))
        elseif last - px < r then inset = r - math.sqrt(math.max(0, r * r - (r - last + px) ^ 2)) end
        local cy = middle + f(px)
        local j, k = i * 2, (2 * n - i + 1) * 2
        local xtext = coord(px)
        points[j - 1], points[j] = xtext, coord(cy - h / 2 + inset)
        points[k - 1], points[k] = xtext, coord(cy + h / 2 - inset)
    end
    points[1], points[3] = "m " .. points[1], "l " .. points[3]
    return table.concat(points, " ", 1, n * 4) .. " "
end

local function smooth(x) x = clamp(x, 0, 1) return x * x * (3 - 2 * x) end

jump.alarm = mp.add_timeout(1, function() wake(0.13) end) -- when the hint leaves, and the timeline after it
jump.alarm:kill()

-- A key moved the video: for a moment the playhead holds by how much, with only the timeline and the time open.
local function seeked(step)
    local now, time = mp.get_time(), state.time or 0
    if c["seek-hint"] == "no" or not state.duration or step == 0 then return end
    if step > 0 and time >= state.duration - 0.1 or step < 0 and time <= 0.05 then return end
    if now < jump.stop and jump.step * step > 0 then
        jump.step = jump.step + step
        jump.w.x = jump.w.x + 4
    else
        jump.step = step
        jump.back, jump.ahead = math.ceil(time), math.ceil(state.duration - time)
    end
    jump.step = clamp(jump.step, -jump.back, jump.ahead)
    jump.stop = now + c["seek-hint-time"]
    jump.alarm:kill() -- nothing may move until then, and nothing is drawn
    jump.alarm.timeout = c["seek-hint-time"]
    jump.alarm:resume()
    if timeline and timeline.p.x <= 0.004 then head:set(time) end -- it was hidden, and stood somewhere else
    wake()
end

local function jump_text()
    local n = math.abs(jump.step)
    return (n < 100 and ("%g"):format(math.floor(n * 100 + 0.5) / 100) or ("%d:%02d"):format(n / 60, n % 60))
end

local feet = {} -- the round inner corners, for as long as they stay the same

-- The card on the timeline: one finished shape that slides out from behind it. Only its place changes while it
-- opens, moves and closes, so mpv never has to draw and blur it anew.
local function slide(card, near, top)
    local w, full = card.w, card.full + 24 * S -- its other end stays behind the timeline
    local tip = top and card.y + card.h or card.y
    local at, path = top and tip - full or tip, draw.rect(0, 0, w, full, 14 * S)
    local function cut(by)
        return top and ("\\clip(0,%d,%d,%d)"):format(near - by, W, H) or ("\\clip(0,0,%d,%d)"):format(W, near + by)
    end
    put(draw.shadow(path, 1, 5 * S, card.x, card.h == card.full and draw.hole(card.x, card.y, w, card.h, 14 * S) or cut(2 * S), at))
    return function()
        put(draw.shape(path, C.surface, 1, cut(4 * S), card.x, at))
        local f = math.min(12 * S * (1 - clamp(card.up / 6, 0, 1)), math.abs(tip - near) - 14 * S)
        if f <= 0.5 then return end
        local key = ("%.2f %.2f"):format(f, w)
        if key ~= feet.key then
            local up, over = top and f or -f, (top and -4 or 4) * S
            local function foot(side, out)
                return draw.rounded({ { side - out, over, 0 }, { side - out, up - (top and -1 or 1), 0 }, { side, up - (top and -1 or 1), 0 },
                    { side, 0, f }, { side + out * (f + 1), 0, 0 }, { side + out * (f + 1), over, 0 } })
            end
            feet.key, feet.path = key, foot(0, -1) .. foot(w, 1)
        end
        put(draw.shape(feet.path, C.surface, 1, nil, card.x, near))
    end
end

-- The timeline and the card of the preview as one shape, with round inner corners between them.
local function joined(card, x, y, w, h)
    local top = timeline.zone == "top"
    local near, far = top and y + h or y, top and y or y + h -- edges of the timeline: at the card, and away from it
    local tip = top and card.y + card.h or card.y
    local loose = 1 - clamp(card.up / 6, 0, 1)
    local round = math.min(14 * S, math.abs(tip - near) / 2)
    local foot = math.min(12 * S * loose, math.abs(tip - near) / 2) -- or it stands above a card that is nearly gone
    local p = { { x, far, 18 * S } }
    local function shoulder(at, side, first)
        local u = math.abs(side - at)
        if u < 0.5 then return end
        local outer, inner = { at, near, math.min(18 * S, 0.6 * u) }, { side, near, math.min(foot, 0.4 * u) }
        p[#p + 1] = first and outer or inner
        p[#p + 1] = first and inner or outer
    end
    shoulder(x, card.x, true)
    p[#p + 1] = { card.x, tip, round }
    p[#p + 1] = { card.x + card.w, tip, round }
    shoulder(x + w, card.x + card.w, false)
    p[#p + 1] = { x + w, far, 18 * S }
    return draw.rounded(p)
end

-- The same while they fade in or out. Nothing may lie on something else then, and a shape as wide as the screen must not change
-- for every picture. So these are finished shapes that move, cut at whole pixels: the plate, the card, and between them its feet.
local function fading(card, x, y, w, h, away, a)
    local top = timeline.zone == "top"
    local near = (top and y + h or y) + away
    local tip = top and card.y + card.h or card.y
    local tall = math.abs(tip - near)
    local full, foot = card.full + 24 * S, 12 * S
    local at = top and tip - full or tip
    local ends = card.x - x < 30 * S or x + w - card.x - card.w < 30 * S -- a round end of the plate meets a foot of the card
    local beside = ends and 50 * S or foot
    local x0, x1 = math.floor(card.x - beside), math.ceil(card.x + card.w + beside) -- around the card
    -- the part of the screen between two heights over the edge of the timeline
    local function band(from, to, left, right)
        local base, up = math.floor(near), top and 1 or -1
        local y0, y1 = base + up * math.floor(from), base + up * math.floor(to)
        return ("\\clip(%d,%d,%d,%d)"):format(left, math.min(y0, y1), right, math.max(y0, y1))
    end
    local function shadow(tall, y, cut)
        put(draw.shape(draw.rect(0, 0, card.w, tall, 14 * S), C.black, a * 0.34, ("\\blur%.1f%s"):format(5 * S, cut), card.x, y))
    end
    if tall < 28 * S then shadow(card.h, card.y, "")
    else -- both ends of the card at their places, and cut between them
        shadow(full, at, band(14 * S, 9999, 0, W))
        shadow(full, top and card.y or card.y + card.h - full, band(-9999, 14 * S, 0, W))
    end
    local plate = draw.rect(x, y, w, h, 18 * S)
    put(draw.shape(plate, C.surface, a, ("\\clip(0,0,%d,%d)"):format(x0, H), 0, away))
    put(draw.shape(plate, C.surface, a, ("\\clip(%d,0,%d,%d)"):format(x1, W, H), 0, away))
    if ends or card.up > 0 or tall < 28 * S then -- or a card that is hardly there: this part changes
        local left, right = math.max(x, x0 - 40 * S), math.min(x + w, x1 + 40 * S)
        put(draw.shape(joined(card, left, y + away, right - left, h), C.surface, a, ("\\clip(%d,0,%d,%d)"):format(x0, x1, H)))
        return
    end
    put(draw.shape(plate, C.surface, a, band(-9999, -4 * S, x0, x1), 0, away))
    local key = ("%.2f %.2f %s"):format(card.w, S, timeline.zone)
    if key ~= feet.whole then
        local v = top and 1 or -1
        feet.whole, feet.skirt = key, draw.rounded({ { -60 * S, 0, 0 }, { 0, 0, foot }, { 0, v * 40 * S, 0 }, { card.w, v * 40 * S, 0 },
            { card.w, 0, foot }, { card.w + 60 * S, 0, 0 }, { card.w + 60 * S, -v * 20 * S, 0 }, { -60 * S, -v * 20 * S, 0 } })
    end
    put(draw.shape(feet.skirt, C.surface, a, band(-4 * S, 13 * S, x0, x1), card.x, near))
    put(draw.shape(draw.rect(0, 0, card.w, full, 14 * S), C.surface, a, band(13 * S, 9999, x0, x1), card.x, at))
end

-- Half of the gap between two chapters.
local function air(seg, other) return not other and 0 or (seg.hot or other.hot) and 2.5 * S or 1.5 * S end

-- The segments of the timeline: chapters, or only what the settings ask for.
local function timeline_parts()
    if timeline.chapters ~= chapters then
        local shows, list = c["timeline-shows"], {}
        for _, chapter in ipairs(chapters) do
            local hot = chapter.kind and shows[chapter.kind]
            local last = list[#list]
            if shows.chapters or hot or not last or last.hot then list[#list + 1] = { from = chapter.from, to = chapter.to, hot = hot }
            else last.to = chapter.to end
        end
        timeline.chapters, timeline.parts = chapters, list
    end
    return timeline.parts
end

local function draw_timeline(dt, now)
    local x, y, w, h = place(timeline)
    local a = clamp(timeline.p.x, 0, 1)
    local duration = state.duration
    if a <= 0.004 and jump.step == 0 then head:set(state.time or 0) end -- or it runs there from where it was last seen
    if a <= 0.004 or not duration or duration <= 0 then return end
    local card = thumb.card
    local away = draw.eighth((1 - a) * (timeline.zone == "top" and -12 or 12) * S)
    local whole, base -- the plate, and where it stands in the list
    if card and card.joined and a < 1 then
        put(draw.shadow(draw.rect(x, y, w, h, 18 * S), a, 5 * S, 0, nil, away))
        fading(card, x, y, w, h, away, a)
    elseif card and card.joined then
        put(draw.shadow(draw.rect(x, y, w, h, 18 * S), a, 5 * S, nil, draw.hole(x, y, w, h, 18 * S)))
        if card.x - x >= 30 * S and x + w - card.x - card.w >= 30 * S then -- not at the round ends
            local body = slide(card, timeline.zone == "top" and y + h or y, timeline.zone == "top")
            whole = draw.rect(x, y, w, h, 18 * S)
            put(draw.shape(whole, C.surface, a))
            base = #out
            body()
        else
            put(draw.shadow(draw.rect(0, card.y, card.w, card.h, 14 * S), a, 5 * S, card.x, draw.hole(card.x, card.y, card.w, card.h, 14 * S)))
            whole = joined(card, x, y, w, h)
            put(draw.shape(whole, C.surface, a))
            base = #out
        end
    else
        draw.down = away
        plate(x, y, w, h, 18 * S, a)
        whole, base = draw.rect(x, y, w, h, 18 * S), #out
    end
    draw.down = away
    local first_track = #out + 1

    local middle, open, left, width = y + h / 2, lerp(0.3, 1, a), 22 * S, W - 44 * S
    local function X(t) return left + width * clamp(t / duration, 0, 1) end
    local time = run.time
    head.t, run.pixel = time, duration / width / 2
    head.k, head.d = jump.step ~= 0 and 375 or 520, jump.step ~= 0 and 39 or 42
    local pixel = duration / width
    if drag or jump.step == 0 and math.abs(head.t - head.x) < 1.5 then head:set(time)
    elseif math.abs(head.t - head.x) < pixel / 4 and math.abs(head.v) < 10 * pixel then head:set(time) -- it goes on with the video
    else head:step(dt) end
    grab.t = drag and now - seek.started > 0.12 and 1 or 0 -- not for a click
    if drag and grab.t == 0 then ui.moving = true end
    grab:step(dt)
    local hx, thick, tall = X(head.x), lerp(4, 6, grab.x) * S, quarter(lerp(28, 30, grab.x) * S * lerp(0.4, 1, a), a < 1 or grab.x ~= grab.t)
    local jumping, digits = jump.step ~= 0, nil
    if jumping then
        local show = now < jump.stop
        digits = 0 -- one by one, so that a new number needs no new measurement
        for digit in jump_text():gmatch(".") do digits = digits + draw.width(digit, 16 * S, 600, true) end
        jump.open.t = show and 1 or 0
        jump.open.k, jump.open.d = show and 375 or 1400, show and 24 or 75
        jump.w.t = math.max(40, digits / S + 31)
        if jump.open.x == 0 then jump.w:set(jump.w.t) end
        local open = math.max(0, jump.open:step(dt))
        jump.a = show and clamp((open - 0.6) / 0.4, 0, 1) or math.max(0, jump.a - dt / 0.06)
        thick, tall = lerp(thick, jump.w:step(dt) * S, open), lerp(tall, 28 * S, math.min(1, open))
        -- it stays inside of the round ends
        hx = lerp(hx, clamp(hx, x + 4 * S + thick / 2, x + w - 4 * S - thick / 2), math.min(1, open))
        if open == 0 and not show then jump.step = 0 end
    end
    local gap = thick / 2 + 4 * S

    local waving = c.wave == "yes"
    if waving then
        local front = clamp(wave.front + (state.pause and not drag and 1 or -1) * dt * 1100 * S, 0, W + 90 * S)
        if front ~= wave.front or drag or wave.energy > 0.01 then ui.moving = true end
        if not state.pause then run.pixel = 0 end -- it creeps: as often as a film has pictures is enough
        wave.front = front
        wave.energy = lerp(wave.energy, drag and 1.6 or 0, 1 - math.exp(-dt * 9))
        if not state.pause or drag then wave.phase = wave.phase + math.min(now - wave.at, 0.1) * (drag and 7 or 2.6) end
        wave.at = now
    end
    local function lift(px)
        local q = hx - px
        local calm = smooth((wave.front - q) / (90 * S))
        return S * ((1 - calm) * 2.3 + wave.energy) * smooth((q - gap) / (26 * S)) * smooth((px - left) / (16 * S))
            * math.sin((px - left) / S / 46 * 2 * math.pi - wave.phase)
    end

    -- The bars are as wide as the screen, so they must not change with the playhead: each chapter is one shape, cut off left and right of
    -- it at a whole pixel. Only what is between the cuts is drawn anew.
    local cut0, cut1 = waving and 0 or math.floor(hx - gap - 12 * S), math.ceil(hx + gap + 12 * S)
    local segs = timeline_parts()
    local at = thumb.time
    local lists = {}
    local longest, cover = 0, nil
    local function covers(x0, w0, top, sh, round)
        if w0 > longest then longest, cover = w0, draw.hole(x0, top, w0, sh, round) end
    end
    local function bar(name, path) -- all of a colour are one shape
        lists[name] = lists[name] or {}
        table.insert(lists[name], path)
    end
    local function bars(name, path)
        local rest = name == "track" or name == "track_hot"
        put(draw.shape(path, C[name], a, rest and ("\\clip(%d,0,%d,%d)"):format(cut1, W, H) or ("\\clip(0,0,%d,%d)"):format(cut0, H)))
    end
    -- between the cuts: from x to the right, or to the left with side -1. It keeps its shape while it moves with the playhead.
    local function piece(w0, x0, side, top, sh, l, r, name)
        put(draw.shape(draw.rect(side * w0, top, w0, sh, l, r), C[name], a, ("\\clip(%d,0,%d,%d)"):format(cut0, cut1, H), x0))
    end
    for i, seg in ipairs(segs) do
        local swell = timeline.swell[i]
        if not swell then swell = spring(0) timeline.swell[i] = swell end
        swell.t = at and at >= seg.from and at < seg.to and 1 or 0
        swell:step(dt)
        local first, final = i == 1, i == #segs
        local swells = a < 1 or swell.x ~= swell.t
        local sh = quarter((seg.hot and 12 + 6 * swell.x or 16 + 6 * swell.x) * S * open, swells)
        local inner, cut = seg.hot and sh / 2 or quarter(lerp(3, 9, clamp(swell.x, 0, 1)) * S, swells), 3 * S
        local x0, x1 = X(seg.from) + air(seg, segs[i - 1]), X(seg.to) - air(seg, segs[i + 1])
        if x1 - x0 < 2 * S then x1 = x0 + 2 * S end -- very short chapters stay visible
        local rl, rr, top = first and sh / 2 or inner, final and sh / 2 or inner, middle - sh / 2
        local path, add = draw.rect(x0, top, x1 - x0, sh, rl, rr), swell.x ~= swell.t and bars or bar -- one that swells does not change the others
        if x0 < cut0 then add(seg.hot and "play_hot" or "primary", path) end
        if x1 > cut1 then add(seg.hot and "track_hot" or "track", path) end
        if x0 < hx - gap - (jumping and 6 * S or 0) then
            local stop = math.min(x1, hx - gap)
            local r = stop < x1 and cut or rr
            if waving then put(draw.shape(wavy(x0, top, stop - x0, sh, rl, r, lift), C[seg.hot and "play_hot" or "primary"], a))
            elseif stop > cut0 then piece(math.min(stop - x0, 40 * S), stop, -1, top, sh, stop - x0 > 40 * S and 0 or rl, r, seg.hot and "play_hot" or "primary") end
            if not waving then covers(x0, stop - x0, top, sh, math.max(rl, r)) end
        end
        if x1 > hx + gap + (x0 < hx and 6 * S or 0) then -- no crumbs next to the playhead
            local start = math.max(x0, hx + gap)
            if start < cut1 then piece(math.min(x1 - start, 40 * S), start, 0, top, sh, start > x0 and cut or rl, x1 - start > 40 * S and 0 or rr, seg.hot and "track_hot" or "track") end
            covers(start, x1 - start, top, sh, math.max(rl, rr, cut))
        end
    end
    if a == 1 and cover then out[base] = draw.shape(whole, C.surface, a, cover) end
    -- in a fixed order, so that the same picture is the same text
    for _, name in ipairs({ "track", "track_hot", "primary", "play_hot" }) do
        if lists[name] then bars(name, table.concat(lists[name])) end
    end

    -- Where the pointer is. Drawn later, with the card: then the long bars are only sent when they change themselves.
    -- Not where it would leave a crumb: next to the playhead, or at the round ends.
    timeline.mark = at and not drag and math.abs(X(at) - hx) > gap + 6 * S and X(at) > left + 8 * S and X(at) < left + width - 8 * S
        and draw.shape(draw.rect(0, middle - 12 * S, 3 * S, 24 * S, 0), C.surface, a, nil, X(at) - 1.5 * S)
    put(draw.shape(draw.rect(0, middle - tall / 2, thick, tall, thick / 2), C.ink, a, nil, hx - thick / 2))
    if jumping and jump.a > 0 then
        -- the sign is drawn, so that it and the digits stand in the middle as one
        local at, size, b = hx - (digits + 11 * S) / 2, 8 * S, a * jump.a
        put(draw.shape(draw.rect(at, middle - S, size, 2 * S, S), C.surface, b))
        if jump.step > 0 then put(draw.shape(draw.rect(at + size / 2 - S, middle - size / 2, 2 * S, size, S), C.surface, b)) end
        put(draw.text(jump_text(), at + 11 * S, middle, 16 * S, C.surface, b, { an = 4, weight = 600 }))
    end
    y = y + draw.down
    draw.down = 0

    if timeline.want then -- not when only a key has opened it
        add_hit(x, y, x + w, y + h, { id = "timeline", timeline = true })
        -- so does the bottom edge of the screen
        if timeline.zone == "bottom" then add_hit(0, H - 10 * S, W, H, { id = "timeline", timeline = true }) end
    end
    return first_track
end

-- thumbfast hands over its picture, so that the corners can be rounded before mpv draws it.
local function place_picture()
    if not picture.time or not picture.file then return end
    local w, h = picture.w, math.min(picture.h, math.floor(picture.room / picture.scale))
    if h < 1 then
        if picture.drawn then send("overlay-remove", picture.id) end
        picture.drawn, picture.at_x = false, nil
        return
    end
    if picture.x == picture.at_x and picture.y == picture.at_y and h == picture.at_h then return end
    picture.at_x, picture.at_y, picture.at_h, picture.drawn = picture.x, picture.y, h, true
    local command = { "overlay-add", picture.id, picture.x, picture.y, picture.file, 0, "bgra", w, h, w * 4 }
    if picture.scale ~= 1 then
        command[#command + 1] = math.floor(w * picture.scale)
        command[#command + 1] = math.floor(h * picture.scale)
    end
    send(unpack(command))
end

local function show_picture(time, x, y, room)
    if time then
        picture.x, picture.y, picture.room = x, y, room or math.huge -- what does not fit is cut off below
        local key = ("%.1f"):format(time)
        if key ~= picture.time then
            picture.time = key
            send("script-message-to", "thumbfast", "thumb", time, "", "", mp.get_script_name())
        end
        if x then place_picture() end
    elseif picture.time then
        picture.time, picture.at_x = nil, nil
        send("script-message-to", "thumbfast", "clear")
        if picture.drawn then send("overlay-remove", picture.id) end
        picture.drawn = false
    end
end

local function take_picture(json)
    local new = utils.parse_json(json)
    if not picture.time or type(new) ~= "table" or not new.width then return end
    local from, file, w, h = new.thumbnail .. ".bgra", new.thumbnail .. ".round", new.width, new.height
    local info = utils.file_info(from)
    if not info or info.size ~= w * h * 4 then return end
    -- Ours from here on: thumbfast makes a new file for the next one. Moved and not written anew, because others may
    -- have put a link at that name in /tmp. Windows does not rename over a file.
    os.remove(file)
    if not os.rename(from, file) then return end
    local taken = io.open(file, "rb")
    local data = taken and taken:read("*a")
    if taken then taken:close() end
    if not data or #data ~= w * h * 4 then return end
    picture.scale = new.scale_factor or 1
    local rounded, wide = draw.round(data, w, h, 10 * S / picture.scale)
    local ours = io.open(file, "wb")
    if not ours then return end
    ours:write(rounded)
    ours:close()
    picture.old = false
    picture.file, picture.w, picture.h, picture.id, picture.at_x = file, wide, h, new.overlay_id, nil
    if picture.x then place_picture() end
    if not ticker:is_enabled() then flush() end -- or with the next frame
end

local function draw_skip(dt, now)
    local section = skip_section()
    if section and (not skip.on or skip.to ~= section.to) then skip.since, skip.done, skip.to = now, false, section.to end
    skip.on = section ~= nil
    -- what it says stands still while it leaves
    if section and not skip.done then skip.section, skip.left = section, items.time(section.to - (state.time or 0)) end
    if not skip.section then return end
    section = skip.section

    local lw, tw = draw.width(section.label, TEXT * S) + 26 * S, draw.width(skip.left, TEXT * S) + 26 * S
    local full, h = lw + tw + 11 * S, 40 * S
    local x, y = W - 12 * S - full, H - below() * S - h
    skip.x0, skip.y0 = x, y

    local open, near = false, c.near * HIDPI
    for _, piece in ipairs(pieces) do open = open or piece.zone == "bottom" and piece.want end
    near = mouse and mouse.x > x - near and mouse.y > y - near and mouse.y < y + h + near
    local covered = menu.open and menu.up and menu.x.t + menu.w.t > x - 8 * S
    local show = skip.on and not skip.done and not covered and (now - skip.since < 8 or open or near)
    skip.shown = show

    -- comes as a circle that stretches into the button, and leaves as one piece: to the right when clicked
    local slide = 0
    if show then
        skip.a, skip.clicked = math.min(1, skip.a + dt / 0.09), nil
        skip.p.t = 1
        if skip.p.x > 0.4 then skip.w.t = 1 end
    elseif skip.clicked then
        local t = (now - skip.clicked) / 0.16
        slide, skip.a = 24 * S * math.min(1, t) ^ 3, 1 - clamp((t - 0.25) / 0.75, 0, 1)
    else skip.a = math.max(0, skip.a - dt / 0.14) end
    if skip.a <= 0 then
        skip.p:set(0)
        skip.w:set(0)
        skip.clicked = nil
        if not skip.on then skip.section, skip.x0 = nil, nil end
        return
    end
    if skip.a < 1 or skip.clicked then ui.moving = true end

    local over = show and hover and hover.id == "skip"
    if show then
        skip.press.t = over and pressed and pressed.id == "skip" and 0.96 or 1
        skip.round.t, skip.tint.t = over and 16 or 4, over and 1 or 0
        for _, s in ipairs({ skip.p, skip.w, skip.press, skip.round, skip.tint }) do s:step(dt) end
    end
    local a, s, z = skip.a, math.max(0, skip.w.x), lerp(0.8, 1, skip.p.x) * skip.press.x
    local w = lerp(h, full, s)
    x = W - 12 * S - w
    -- it grows from its right end, and is pressed around its middle
    local cx, cy = s < 0.9 and W - 12 * S - h / 2 or x + w / 2, y + h / 2
    local function px(v) return cx + (v - cx) * z + slide end
    local function py(v) return cy + (v - cy) * z end
    plate(px(x), py(y), w * z, h * z, h / 2 * z, a)
    local time_w = tw * math.min(1, s)
    local label_w = w - 8 * S - time_w - 3 * S * math.min(1, s)
    local text = clamp((s - 0.8) / 0.2, 0, 1) * a
    local inner = lerp(16, skip.round.x, math.min(1, s)) * S
    put(draw.shape(draw.rect(px(x + 4 * S), py(y + 4 * S), label_w * z, 32 * S * z, 16 * S, inner),
        color.mix(C.primary, C.ink, 0.6 * clamp(skip.tint.x, 0, 1)), a))
    if time_w > 8 * S then
        put(draw.shape(draw.rect(px(x + w - 4 * S - time_w), py(y + 4 * S), time_w * z, 32 * S * z, 4 * S, 16 * S), C.box, text))
        put(draw.text(skip.left, px(x + w - 4 * S - tw / 2), cy, TEXT * S * z, C.ink, text))
    end
    put(draw.text(section.label, px(x + 4 * S + lw / 2), cy, TEXT * S * z, C.on_primary, text))
    if show and s > 0.5 then add_hit(x, y, x + w, y + h, { id = "skip", act = do_skip }) end
end

-- Volume ------------------------------------------------------------------------

-- The track has a gap at 100, like the chapters of the timeline.
local function volume_track(length)
    local most = math.max(1, state["volume-max"] or 100)
    local first = most > 100 and (length - 3) * math.max(2 / 3, 100 / most) or length
    local parts = { { 0, first, 0, math.min(100, most) } }
    if most > 100 then parts[2] = { first + 3, length, 100, most } end
    return parts
end

local function volume_from_pointer()
    local at = volume.vertical and volume.origin - mouse.y or mouse.x - volume.origin
    at = at / S
    local parts, level = volume_track(volume.length), nil
    for _, part in ipairs(parts) do
        if not level or at > part[1] then level = lerp(part[3], part[4], clamp((at - part[1]) / (part[2] - part[1]), 0, 1)) end
    end
    if parts[2] and at > parts[1][2] - 4 and at < parts[2][1] + 4 then level = 100 end -- it sticks there
    level = math.floor(level + 0.5)
    if level ~= state.volume then
        state.volume = level
        mp.set_property_number("volume", level)
    end
end

local function draw_volume(dt, now)
    if c.volume == "no" or not state.volume then return end
    if volume.drag and mouse then volume_from_pointer() end
    if volume.drag or hover and hover.volume then volume.stop = math.max(volume.stop, now + 0.6) end
    local show = now < volume.stop
    volume.a = clamp(volume.a + (show and dt / 0.09 or -dt / 0.14), 0, 1)
    if volume.a <= 0 then volume.p:set(0) return end
    ui.moving = ui.moving or volume.a < 1
    -- wakes up again when it is time to leave
    if show then volume.p.t = 1 end
    volume.p:step(dt)
    volume.level.t = state.volume
    if volume.drag then volume.level:set(state.volume) else volume.level:step(dt) end

    local side, a = c.volume, volume.a
    local vertical = side == "left" or side == "right"
    local room = (vertical and H / S - 202 or W / S - 24) - 84
    local length = clamp(room, 60, 184)
    local long, away = (length + 84) * S, (1 - volume.p.x) * 12 * S
    if not show then away = (1 - a) * 8 * S end
    local x, y
    if vertical then
        x = side == "left" and 12 * S - away or W - 52 * S + away
        y = clamp((H - long) / 2, 52 * S, math.max(52 * S, H - 150 * S - long))
    else
        x, y = (W - long) / 2, side == "top" and above() * S - away or H - 150 * S + away
    end
    plate(x, y, vertical and 40 * S or long, vertical and long or 40 * S, 20 * S, a)

    -- along the bar from its quiet end, and across it
    local function at(along) return vertical and x + 20 * S or x + along * S, vertical and y + long - along * S or y + 20 * S end

    local parts = volume_track(length)
    local level, head_at = clamp(volume.level.x, 0, parts[#parts][4]), 0
    for _, part in ipairs(parts) do
        if level >= part[3] then head_at = lerp(part[1], part[2], (math.min(level, part[4]) - part[3]) / (part[4] - part[3])) end
    end
    head_at = quarter(head_at * S, volume.level.x ~= volume.level.t) / S
    ui.slider(put, C, S, x + (vertical and 0 or 42 * S), y + (vertical and 42 * S or 0), length, head_at,
        volume.drag, a, vertical, parts, state.mute)

    local ix, iy = at(20)
    local on_icon = hover and hover.id == "mute"
    if on_icon then put(draw.shape(draw.rect(ix - 16 * S, iy - 16 * S, 32 * S, 32 * S, 16 * S), C.hover, a)) end
    put(draw.icon(state.mute and "muted" or "volume", ix, iy, 0.92 * S, 0, C.ink, a))
    local nx, ny = at(length + 64)
    put(draw.text(tostring(math.floor(state.volume + 0.5)), nx, ny, TEXT * S, state.mute and C.dim or C.ink, a, { weight = 600 }))

    volume.vertical, volume.length = vertical, length
    volume.origin = vertical and y + long - 42 * S or x + 42 * S
    if show then
        add_hit(x, y, x + (vertical and 40 * S or long), y + (vertical and long or 40 * S), { id = "volume", volume = true, slide = true })
        add_hit(ix - 18 * S, iy - 18 * S, ix + 18 * S, iy + 18 * S, { id = "mute", volume = true, act = function()
            mp.set_property_bool("mute", not state.mute)
        end })
    end
end

-- Where the card of the preview is. It is a part of the timeline, unless buttons are in the way:
-- then it stands above them.
local function layout_preview(dt)
    thumb.card = nil
    local want = timeline and thumb.time ~= nil and state.duration
        and not (c.volume == "bottom" and volume.a > 0) -- they would share a place
    thumb.p.t = want and 1 or 0
    thumb.p:step(dt)
    local p = thumb.p.x
    if p <= 0.01 or not thumb.last or not timeline then return end
    local info = thumb.info
    local card = { want = want, clock = items.time(thumb.last), title = items.chapter_name(thumb.last) }
    card.picture = info and not info.disabled and c["timeline-shows"].thumbnail and H > 300 * S
    local cw = draw.width(card.clock, TEXT * S)
    if card.picture then
        -- while dragging the video itself is the picture, and a second player would only slow it down. A click is no drag.
        if drag and seek.moved > seek.started then picture.old = true end
        thumb.tall.t = picture.file and not picture.old and 1 or 0 -- without a picture just the line with the time
        if p < 0.05 then thumb.tall:set(thumb.tall.t) end
        card.w, card.full = info.width + 8 * S, lerp(28 * S, info.height + 32 * S, clamp(thumb.tall:step(dt), 0, 1))
        card.title = draw.fit(card.title, TEXT * S, 500, card.w - cw - 40 * S)
    else
        card.w, card.full = cw + 28 * S, 28 * S
        if card.title ~= "" then
            card.title = draw.fit(card.title, TEXT * S, 500, 200 * S)
            card.w = card.w + draw.width(card.title, TEXT * S) + 14 * S
        end
        card.w = math.max(card.w, 104 * S)
    end
    local pointer = 22 * S + (W - 44 * S) * clamp(thumb.last / (state.duration or 1), 0, 1)
    card.x = math.floor(clamp(pointer - card.w / 2, 12 * S, math.max(12 * S, W - 12 * S - card.w)))

    local _, line_y, _, line_h = place(timeline)
    line_y = line_y + draw.eighth((1 - clamp(timeline.p.x, 0, 1)) * (timeline.zone == "top" and -12 or 12) * S)
    card.top = timeline.zone == "top"
    -- Thumbnails draw above every ASS overlay, even the panel.
    if panel and card.picture then
        for _, area in ipairs(panel.areas) do
            local edge = card.top and area.y0 or H - area.y1
            if edge < info.height + ((card.top and above() or below()) + 40) * S
                and card.x < area.x1 + 8 * S and card.x + card.w > area.x0 - 8 * S then
                card.x = math.floor(clamp(area.x1 + 8 * S, 12 * S, W - 12 * S - card.w))
            end
        end
    end
    if card.top then
        card.up, card.joined = 0, true
        card.y, card.h = line_y + line_h, math.floor(card.full * p + 0.5)
        thumb.card = card
        return
    end

    -- Goes by where the card will be in a moment: it rises before it would touch, and is down as soon as there is room.
    local speed = p > 0.1 and thumb.x and (pointer - thumb.x) / dt or 0
    thumb.x, thumb.speed = pointer, lerp(thumb.speed or 0, speed, 1 - math.exp(-dt * 30))
    local at, air = card.x + clamp(thumb.speed * 0.08, -60 * S, 60 * S), 6 * S -- a click elsewhere is no such movement
    local dragged = drag and seek.moved > seek.started
    local rise = 0
    local function avoid(x, y, w)
        if not x then return end
        local share = x < at + card.w + air and x + w > at - air and 1 or 0
        -- While dragging the height goes by how near the buttons are, and not by time: a paused mpv shows nothing
        -- between the pictures of two seeks, and any animation would stop halfway whenever the pointer rests.
        if dragged then share = 1 - smooth((math.max(x - card.x - card.w, card.x - x - w) - air) / (48 * S)) end
        rise = math.max(rise, share * (line_y - y + 8 * S) / S)
    end
    if last_row then
        for _, piece in ipairs(pieces) do if piece.zone == "bottom" and not piece.timeline then avoid(place(piece, true)) end end
    end
    if skip.shown then avoid(skip.x0, skip.y0, W) end
    if want then -- one that leaves stays what it is
        if dragged then
            thumb.rest = (thumb.rest or thumb.up.x - rise) * math.exp(-dt * 20) -- of the height before the drag
            thumb.up:set(rise + thumb.rest)
        elseif seek.busy or state.pause and mp.get_time() < (seek.at or 0) + 0.1 then ui.moving = true -- nothing would be seen yet
        else thumb.up.t, thumb.rest = rise, nil end
    end
    if p < 0.1 then thumb.up:set(thumb.up.t) end
    card.up = thumb.up:step(dt)
    if card.up <= 0 and thumb.up.t == 0 then thumb.up:set(0) card.up = 0 end -- it lands on the timeline, and does not swing on below
    card.joined = card.up < 6
    -- On the timeline it grows out of it. Above the buttons it grows from the line with the time, which fades in and out.
    local free = clamp(card.up / 6, 0, 1)
    card.a = lerp(1, clamp(p / 0.2, 0, 1), free)
    -- whole pixels, like the picture in it
    card.h = math.floor(lerp(28 * S * free, card.full, lerp(p, clamp((p - 0.2) / 0.8, 0, 1), free)) + 0.5)
    card.y = math.floor(line_y - card.up * S + 0.5) - card.h
    thumb.card = card
end

local function draw_preview()
    local card, p = thumb.card, clamp(thumb.p.x, 0, 1)
    if not card then show_picture() return end
    local x, y, w, h = card.x, card.y, card.w, card.h
    if not card.joined then
        local path = draw.standing(0, 0, w, h, 14 * S * math.min(1, (card.up - 6) / 12), 14 * S)
        put(draw.shadow(path, card.a, 5 * S, x, draw.hole(x, y, w, h, 14 * S), y))
        put(draw.shape(path, C.surface, card.a, nil, x, y))
    end
    local a = card.joined and clamp((p - 0.6) / 0.4, 0, 1) or card.a
    local base = card.top and y + 14 * S or y + h - 14 * S
    if card.title ~= "" then
        put(draw.text(card.clock, x + 14 * S, base, TEXT * S, C.ink, a, { an = 4 }))
        put(draw.text(card.title, x + w - 14 * S, base, TEXT * S, C.dim, a, { an = 6 }))
    else
        put(draw.text(card.clock, x + w / 2, base, TEXT * S, C.ink, a))
    end
    -- mpv cannot fade a picture, but it can cut it off below: it comes and goes with the height of the card.
    local room = timeline.p.x > 0.5 and h - 32 * S or 0
    if card.picture and (card.want and not picture.old or picture.drawn) then
        -- one that leaves asks for no other
        show_picture(card.want and not picture.old and thumb.last or tonumber(picture.time), math.floor(x + 4 * S + 0.5),
            math.floor((card.top and y + 28 * S or y + 4 * S) + 0.5), room)
    elseif card.picture and card.want and not drag then show_picture(thumb.last, nil, nil, 0)
    else show_picture() end
end

local function draw_tip(dt, now)
    local seg = hover and hover.seg
    if panel and seg and seg.height == 28 and seg.item.menu then seg = nil end
    if seg ~= tip.seg_now then tip.seg_now, tip.since = seg, now end
    local ready = seg and not menu.open and seg.item.tip and now - tip.since > 0.45
    if seg and not ready and seg.item.tip then ui.moving = true end
    tip.p.t = ready and 1 or 0
    if ready then tip.seg, tip.text = seg, value(seg.item.tip) end
    tip.p:step(dt)
    local p = tip.p.x
    if p <= 0.01 or not tip.seg or not tip.seg.x0 then return end
    local top = tip.seg.height == 28
    local w, h = draw.width(tip.text, TEXT * S) + 24 * S, 30 * S
    local x = clamp((tip.seg.x0 + tip.seg.x1) / 2 - w / 2, 12 * S, W - 12 * S - w)
    local y = top and 48 * S - (1 - p) * 8 * S or H - 58 * S - h + (1 - p) * 8 * S
    if last_row and not top then -- next to the row: the timeline is below it, and the skip button above
        local side, x0, x1 = nil, W, 0
        for _, piece in ipairs(pieces) do for _, other in ipairs(piece.segs) do if other == tip.seg then side = piece.side end end end
        for _, piece in ipairs(pieces) do
            if piece.zone == "bottom" and piece.side == side and not piece.timeline then
                local px, _, pw = place(piece, true)
                if px then x0, x1 = math.min(x0, px), math.max(x1, px + pw) end
            end
        end
        x = side == "right" and x0 - 8 * S - w + (1 - p) * 8 * S or x1 + 8 * S - (1 - p) * 8 * S
        y = H - 72 * S - h / 2
    end
    plate(x, y, w, h, 15 * S, clamp(p, 0, 1), C.hover)
    put(draw.text(tip.text, x + w / 2, y + h / 2, TEXT * S, C.ink, p))
end

local function draw_menu(dt)
    if not menu.open and menu.h.x < 4 then return end
    local wide, tall, shown = menu_size()
    local seg = menu.seg
    local from_x, from_w = seg and seg.x0 or W / 2, seg and seg.x1 and seg.x1 - seg.x0 or 40 * S
    if menu.open then
        menu.w.t, menu.h.t = wide, tall
        menu.x.t = clamp(from_x + from_w / 2 - wide / 2, 12 * S, W - 12 * S - wide)
    else
        menu.w.t, menu.h.t, menu.x.t = from_w, 0, from_x
    end
    menu.w:step(dt)
    menu.h:step(dt)
    menu.x:step(dt)
    menu.scroll:step(dt)
    if not menu.open and menu.h.x < 4 then menu.h:set(0) return end

    local x, w, h = menu.x.x, math.max(20 * S, menu.w.x), math.max(0, menu.h.x)
    local y = menu.up and H - below() * S - h or above() * S
    local inside = ui.surface(put, C, S, x, y, w, h, tall, wide, 327 * S) -- eight rows

    -- the contents stand still while the plate grows around them
    local left = x + (w - wide) / 2
    local top = menu.up and y + h - tall or y
    local cx0, cx1 = math.max(x, left) + 6 * S, math.min(x + w, left + wide) - 6 * S
    local function clip(y0, y1) return ("\\clip(%.1f,%.1f,%.1f,%.1f)"):format(cx0, math.max(y + 6 * S, y0), math.max(cx0, cx1), math.min(y + h - 6 * S, y1)) end
    local all = clip(y, y + h)
    put(draw.shape(draw.rect(left + 6 * S, top + 6 * S, wide - 12 * S, 32 * S, 14 * S), C.box, inside, all))
    put(draw.icon("search", left + 24 * S, top + 22 * S, 0.83 * S, 0, C.dim, inside, all))
    local tx = left + 40 * S
    if menu.query == "" then
        put(draw.text("Type to search " .. menu.data.name, tx + 4 * S, top + 22 * S, TEXT * S, C.dim, inside, { an = 4, extra = all }))
    else
        put(draw.text(menu.query, tx, top + 22 * S, TEXT * S, C.ink, inside, { an = 4, extra = all }))
        tx = tx + draw.width(menu.query, TEXT * S) + 1 * S
    end
    put(draw.shape(draw.rect(tx, top + 14 * S, 1.5 * S, 16 * S, 0), C.ink, inside, all))

    local list_top = top + 44 * S
    -- rows that scroll keep to the round corners at the bottom
    local list_end = math.max(list_top, math.min(y + h, top + tall) - 6 * S)
    local rows = ("\\clip(%d,%d,%d,%d)"):format(cx0, math.max(y + 6 * S, list_top), math.ceil(math.max(cx0, cx1)), math.ceil(list_end))
    local corner = list_end - 14 * S
    local last_rows = rows .. "\\clip(5," .. draw.standing(cx0, list_end - 60 * S, math.max(1, cx1 - cx0), 60 * S, 14 * S, 0) .. ")"
    if menu.open then add_hit(x, y, x + w, y + h, { id = "menu", menu = true }) end
    if #menu.rows == 0 then
        local none = menu.query == "" and "Nothing here" or "Nothing matches"
        put(draw.text(none, left + 18 * S, list_top + 16 * S, TEXT * S, C.dim, inside, { an = 4, extra = rows }))
    end
    for i = math.max(1, math.floor(menu.scroll.x)), math.min(#menu.rows, math.ceil(menu.scroll.x) + shown + 1) do
        local row = menu.rows[i]
        local ry = list_top + (i - 1 - menu.scroll.x) * 35 * S
        local active = i == menu.at
        local first, last = i == 1, i == #menu.rows
        local visible = ry + 32 * S > list_top and ry < list_end
        local rows = ry + 32 * S > corner and last_rows or rows
        local rx, rw = left + 6 * S, wide - 12 * S
        ui.row(visible and put, C, S, row, active, false, first, last, rx, ry, rw, inside, rows, dt)
        if visible then
            local right = (row.chosen and 36 or 12) * S
            if row.hint then
                put(draw.text(row.hint, rx + rw - right, ry + 16 * S, 12 * S, C.dim, inside, { an = 6, extra = rows }))
                right = right + draw.width(row.hint, 12 * S) + 12 * S
            end
            local text = draw.fit(row.text, TEXT * S, 500, rw - right - 12 * S)
            put(draw.text(text, rx + 12 * S, ry + 16 * S, TEXT * S, C.ink, inside, { an = 4, extra = rows }))
            if row.chosen then put(draw.icon("check", rx + rw - 18 * S, ry + 16 * S, 0.83 * S, 0, C.primary, inside, rows)) end
        end
        if menu.open and ry + 32 * S > list_top and ry < top + tall - 6 * S then
            add_hit(left + 6 * S, math.max(ry - S, list_top), left + wide - 6 * S, math.min(ry + 33.5 * S, top + tall), { id = "row" .. i, menu = true, row = i, act = function() choose(row) end })
        end
    end
end

-- Pausing: a turning cookie melts into a calm rounded square. Playing: the square comes to life again.
local pulse = {
    m = spring(0, 380, 26), z = spring(1), q = spring(0, 420, 22), turn = spring(0, 180, 20), a = spring(0, 420, 36), left = 0,
}
local BARS = { { { -13, -15 }, { -7, -15 }, { -7, 15 }, { -13, 15 } }, { { 7, -15 }, { 13, -15 }, { 13, 15 }, { 7, 15 } } }
local PLAY = { { { -10, -16 }, { 3, -8 }, { 3, 8 }, { -10, 16 } }, { { 3, -8 }, { 16, 0 }, { 16, 0 }, { 3, 8 } } }

local function fire_pulse()
    if c["pulse-opacity"] == 0 then return end
    local paused = state.pause
    if pulse.a.x < 0.05 then
        pulse.m:set(paused and 0 or 1)
        pulse.turn:set(paused and -math.rad(40) or 0)
        pulse.z:set(paused and 0.72 or 0.8)
        pulse.q:set(paused and 0.14 or -0.10)
        pulse.q.t = 0
    else
        pulse.q.v = pulse.q.v + (paused and 2 or -2)
    end
    pulse.paused, pulse.m.t, pulse.left = paused, paused and 1 or 0, paused and 0.56 or 0.42
end

local function draw_pulse(dt)
    pulse.left = pulse.left - dt
    local on, paused = pulse.left > 0, pulse.paused
    if on then ui.moving = true elseif pulse.a.x <= 0.01 then return end
    -- pausing sinks back, playing blooms away
    pulse.a.t, pulse.z.t = on and 1 or 0, on and 1 or paused and 0.86 or 1.18
    pulse.turn.t = paused and 0 or math.rad(on and 40 or 60)
    for _, s in ipairs({ pulse.m, pulse.z, pulse.q, pulse.turn, pulse.a }) do s:step(dt) end
    local a, m, q = clamp(pulse.a.x, 0, 1), clamp(pulse.m.x, -0.08, 1.08), pulse.q.x
    local sx, sy, cx, cy = pulse.z.x * S * (1 + q), pulse.z.x * S * (1 - 0.8 * q), W / 2, H / 2
    local outer, inner, back = {}, {}, {}
    for i = 1, 108 do
        local angle = i / 108 * 2 * math.pi
        local cos, sin = math.cos(angle), math.sin(angle)
        local r = lerp(46 * (1 + 0.07 * math.cos(9 * (angle - pulse.turn.x))), 40 / (cos ^ 4 + sin ^ 4) ^ 0.25, m)
        local cmd = i == 1 and "m " or i == 2 and "l " or ""
        outer[i] = ("%s%d %d"):format(cmd, (cx + (r + 5) * cos * sx) * draw.fine, (cy + (r + 5) * sin * sy) * draw.fine)
        local point = ("%d %d"):format((cx + r * cos * sx) * draw.fine, (cy + r * sin * sy) * draw.fine)
        inner[i] = cmd .. point
        back[109 - i] = (i == 108 and "m " or i == 107 and "l " or "") .. point
    end
    -- the rim is a ring, so that it does not darken the body, and the sign stays strong
    local body = c["pulse-opacity"] / 100
    put(draw.shape(table.concat(outer, " ") .. " " .. table.concat(back, " "), C.surface, a * body * 0.6))
    put(draw.shape(table.concat(inner, " "), C.primary, a * body))
    a = a * 0.95
    local path = {}
    m = math.max(0, m) -- the triangle would cross itself
    for i, bar in ipairs(BARS) do
        local points = {}
        for j, p in ipairs(bar) do
            points[j] = { cx + lerp(PLAY[i][j][1], p[1], m) * sx, cy + lerp(PLAY[i][j][2], p[2], m) * sy }
        end
        path[i] = draw.polygon(points)
    end
    put(draw.shape(table.concat(path), C.on_primary, a,
        ("\\bord%.2f\\3c%s\\3a&H%02X&"):format(1.75 * pulse.z.x * S, color.ass(C.on_primary), math.floor((1 - a) * 255))))
end

local function draw_line()
    local shown = c["progress-line"] == "always" or c["progress-line"] == "window" and not state.fullscreen
    if not shown or not state.duration or state.duration <= 0 then return end
    -- It leaves through the edge before the timeline is there, and comes back after it. All in whole pixels: it stands
    -- there for hours, and what has not moved a pixel is not sent again.
    local away = timeline and clamp(2 * timeline.p.x, 0, 1) or 0
    if away == 1 then return end
    local function px(n) return math.max(1, math.floor(n * S + 0.5)) end
    local rim, tall = px(2), px(4)
    local y = H - math.floor((1 - away) * (rim + tall) + 0.5)
    -- the times stand where the timeline has them
    local function X(t) return math.floor(22 * S + (W - 44 * S) * clamp(t / state.duration, 0, 1) + 0.5) end
    local now = X(run.time)
    run.pixel, run.line = state.duration / (W - 44 * S), true
    local paths = { primary = {}, ink = {}, track = {}, hot = {} }
    local function bar(from, to, played, rest)
        local stop, start = math.min(to, now), math.max(from, now + tall)
        if stop > from then
            table.insert(paths[played], draw.rect(from, 0, stop - from, tall, from > 0 and tall / 2 or 0, stop < W and tall / 2 or 0))
        end
        if to - start > tall then
            table.insert(paths[rest], draw.rect(start, 0, to - start, tall, start > 0 and tall / 2 or 0, to < W and tall / 2 or 0))
        end
    end
    local parts, from = timeline and timeline_parts() or {}, 0
    for i, part in ipairs(parts) do
        if part.hot then
            local x0, x1 = i == 1 and 0 or X(part.from), i == #parts and W or X(part.to)
            if x0 - px(3) > from then bar(from, x0 - px(3), "primary", "track") end
            bar(x0, x1, "ink", "hot")
            from = x1 + px(3)
        end
    end
    if from < W then bar(from, W, "primary", "track") end
    put(draw.shape(draw.rect(0, 0, W, rim + tall, 0), C.surface, 1, nil, 0, y))
    -- what is ahead of an ending must not look as if it had been watched
    local fills = { primary = C.primary, ink = C.ink, track = C.track, hot = color.mix(C.track, C.track_hot, 0.5) }
    for _, name in ipairs({ "track", "hot", "primary", "ink" }) do
        if #paths[name] > 0 then put(draw.shape(table.concat(paths[name]), fills[name], 1, nil, 0, y + rim)) end
    end
end

-- Frame ----------------------------------------------------------------------

local last = 0
local stay = 0 -- keep drawing until then
local flash = 0 -- the title shows until then
local layout_key

local function gap_to(x, y, w, h)
    if not mouse then return math.huge end
    local dx = math.max(x - mouse.x, 0, mouse.x - x - w)
    local dy = math.max(y - mouse.y, 0, mouse.y - y - h)
    return math.sqrt(dx * dx + dy * dy)
end

local function reveal(now)
    local near = {}
    for _, piece in ipairs(pieces) do
        local x, y, w, h = place(piece)
        -- the bottom opens as one
        local key = (piece.zone == "bottom" or piece.timeline) and piece.zone or piece
        if x then near[key] = math.min(near[key] or math.huge, gap_to(x, y, w, h)) end
        piece.corner = x and piece.zone == "top" and x < 330 * S
    end
    local corner = false
    local limit = math.min(c.near * HIDPI, H * 0.13)
    for _, piece in ipairs(pieces) do
        local distance = near[(piece.zone == "bottom" or piece.timeline) and piece.zone or piece] or math.huge
        local inside = distance < limit * (piece.near and 1.5 or 1)
        if piece.near then piece.near = inside
        elseif inside then
            piece.since = piece.since or now -- a quick pass does not count
            if now - piece.since >= 0.08 then piece.near = true end
            ui.moving = true
        end
        if not inside or piece.near then piece.since = nil end
        local held = menu.open and (piece.zone == "bottom") == menu.up or drag and piece.zone == timeline.zone
        local titled = false
        for _, seg in ipairs(piece.segs) do titled = titled or seg.item.title end
        piece.want = piece.near or held or titled and now < flash
        local jumping = (piece.timeline or piece.clock) and not piece.want and now < jump.stop + 0.12
        piece.p.t = (piece.want or jumping) and 1 or 0
        if piece.timeline or piece.clock then
            local top = piece.zone == "top" and not piece.timeline
            piece.p.k, piece.p.d = jumping and 900 or top and 260 or 240, jumping and 60 or top and 24 or 31
        end
        corner = corner or piece.corner and piece.p.t == 1
    end
    -- a panel does not move back into the corner from under the pointer
    if corner ~= covered and (corner or not on_panel) then
        covered = corner
        publish()
    end
end

-- What the buttons drew last. While only the pointer moves along the timeline they stay the same.
local kept = { at = 0 }

local clock
local period, due = 1 / 60, 0
local function frame()
    local now = mp.get_time()
    local dt = ui.steps(now - last, period)
    last = now
    if not C or W < 1 then return end
    ui.moving = false
    if not seek.busy and not drag then state.time = mp.get_property_number("time-pos") or state.time end
    run.on(now, seek.busy or drag)

    local still = kept.hits and now - kept.at < 0.1 and not (run.line and run.wait < 0.1)
    run.pixel, run.line = nil, still and run.line
    if not still then
        local key = {}
        for _, piece in ipairs(pieces) do
            for _, seg in ipairs(piece.segs) do
                local on = not seg.item.when or seg.item.when()
                if seg.item.count then key[#key + 1] = seg.item.count() end
                key[#key + 1] = on and (seg.item.text and seg.item.text():gsub("%d", "0") or "+") or "-"
            end
        end
        key = table.concat(key, "|") .. W .. "x" .. H .. "@" .. S
        if key ~= layout_key then layout_key = key fit() end
    end

    reveal(now)
    -- the pointer, against what was on screen a moment ago
    hover = drag and { id = "timeline", timeline = true } or find_hit()
    if hover and hover.menu and hover.row and mouse.moved then menu.at = hover.row end
    if mouse then mouse.moved = false end
    if hover and hover.timeline and not menu.open and mouse and state.duration then
        thumb.time = timeline_time(mouse.x)
        thumb.last = thumb.time
    else thumb.time = nil end
    if drag and seek.fast and now - seek.moved > 0.15 then
        seek_to(state.time) -- the pointer rests: show the very frame, and its subtitles
    end
    -- a click on the title opens the episodes, a pull moves the window
    if pressed and pressed.seg and pressed.seg.item.title and mouse
        and math.abs(mouse.x - pressed.x) + math.abs(mouse.y - pressed.y) > 6 * S then
        pressed, held = nil, false
        mp.command("begin-vo-dragging")
    end

    still = still and not (hover and hover.seg) and not pressed and not menu.open
    for _, piece in ipairs(pieces) do
        piece.p:step(dt)
        still = still and piece.p.x == piece.p.t
    end
    out, hits = {}, {}
    if still then
        for i, line in ipairs(kept.out) do out[i] = line end
        for i, hit in ipairs(kept.hits) do hits[i] = hit end
    else
        draw_line()
        for _, piece in ipairs(pieces) do if not piece.timeline then draw_piece(piece, dt, now) end end
        kept.at, kept.hits = now, nil
        if not ui.moving and not (hover and hover.seg) and not menu.open then kept.out, kept.hits = { unpack(out) }, { unpack(hits) } end
    end
    layout_preview(dt)
    local first_plate = #out + 1
    if timeline then timeline.mark = nil end
    local first_track = timeline and draw_timeline(dt, now) or #out + 1
    local first_card = #out + 1
    put(timeline and timeline.mark)
    draw_skip(dt, now)
    draw_preview()
    draw_volume(dt, now)
    draw_menu(dt)
    draw_tip(dt, now)
    draw_pulse(dt)
    bind()

    show(controls, 1, first_plate - 1)
    show(plates, first_plate, first_track - 1)
    show(track, first_track, first_card - 1)
    show(cards, first_card, #out)
    local changed = flush()
    ticker:kill()
    -- the playhead moves by itself, in a short clip as often as a film has pictures
    run.wait = run.pixel and not state.pause and clamp(run.pixel / (state.speed or 1), 1 / 24, 0.25) or 0.25
    clock:kill()
    clock.timeout = run.wait
    clock:resume()
    local sent = mp.get_time()
    local last_one = not ui.moving and not drag and now > stay
    if last_one and not (changed and state.pause) then return end
    due = ui.next_frame(state.pause, period, due, now, sent, drag or seek.busy)
    if last_one then return end
    ticker.timeout = math.max(0, due - mp.get_time())
    ticker:resume()
end

ticker = mp.add_timeout(1, frame)
ticker:kill()

local checked = -1
local function find_period()
    checked = mp.get_time()
    period = ui.period()
end

wake = function(seconds, pointer)
    if not pointer then kept.at = 0 end
    stay = math.max(stay, mp.get_time() + (seconds or 0))
    if not ticker:is_enabled() then
        if mp.get_time() > checked + 1 then find_period() end
        due, last = ui.first_frame(state.pause, period, due, mp.get_time(), last)
        ticker.timeout = math.max(0, due - mp.get_time())
        ticker:resume()
    end
end

-- The clock and the timeline move on by themselves, a few times a second at least.
clock = mp.add_periodic_timer(0.25, function()
    if ticker:is_enabled() or not C then return end
    frame()
end)

-- Keys -----------------------------------------------------------------------

-- The keys that seek or change the volume, so that ours is shown and not the text of mpv.
local PREFIX = { ["no-osd"] = true, ["osd-auto"] = true, ["osd-bar"] = true, ["osd-msg"] = true, ["osd-msg-bar"] = true,
    repeatable = true, async = true, sync = true, ["expand-properties"] = true, raw = true }
local keys -- { key, command, step or nil }

local function find_keys()
    keys = {}
    local best = {}
    for _, binding in ipairs(mp.get_property_native("input-bindings", {})) do
        local other = best[binding.key]
        if binding.section == "default" and (not other or other.is_weak and not binding.is_weak
            or other.is_weak == binding.is_weak and binding.priority >= other.priority) then best[binding.key] = binding end
    end
    for key, binding in pairs(best) do
        local words = {}
        for word in binding.cmd:gmatch("%S+") do words[#words + 1] = word end
        while PREFIX[words[1]] do table.remove(words, 1) end
        local verb, what, how = words[1], words[2], words[3] or ""
        if binding.cmd:find("[;#]") then -- more than one command: leave it alone
        elseif verb == "seek" and tonumber(what) and not how:match("absolute") and not how:match("percent") then
            keys[#keys + 1] = { key = key, command = binding.cmd, step = tonumber(what) }
        elseif (verb == "add" or verb == "set" or verb == "multiply" or verb == "cycle") and (what == "volume" or what == "mute") then
            keys[#keys + 1] = { key = key, command = binding.cmd }
        end
    end
end

local function bind_keys()
    if not keys then find_keys() end
    for _, key in ipairs(keys) do
        local command = key.command
        if key.step and c["seek-hint"] ~= "no" then
            command = ("no-osd %s; script-message-to %s seeked %s"):format(command, mp.get_script_name(), key.step)
        elseif not key.step and c.volume ~= "no" then command = "no-osd " .. command end
        if command ~= (key.bound or key.command) then
            mp.commandv("keybind", key.key, command)
            key.bound = command
        end
    end
end

-- Settings -------------------------------------------------------------------

local conf = mp.command_native({ "expand-path", "~~/script-opts/expressive-osc.conf" })
local conf_stamp
local system = { font = nil, color = nil }

publish = function()
    if not C then return end
    local top = covered and above() or 12
    -- A horizontal volume bar is centred. Narrow windows need the next row.
    if c.volume == "top" and W < 992 * S and covered then top = above() + 48 end
    local message, beside = top, c.volume == "left" and 60 or 12
    for _, area in ipairs(panel and panel.areas or {}) do beside = math.max(beside, area.x1 / S + 8) end
    if menu.open and not menu.up then
        local _, tall = menu_size()
        message = math.max(top, above() + tall / S + 8)
    end
    mp.set_property_native("user-data/expressive-osc/ui", {
        version = 1, dir = mp.get_script_directory(), font = draw.font, colors = C, scale = S,
        w = W, h = H, top = top, message = message, beside = beside, menu = panel and menu.open or false, bottom = c.volume == "bottom" and 158 or 104,
        left = c.volume == "left" and 60 or 12, right = c.volume == "right" and 60 or 12,
    })
end

local function apply_look()
    C = color.palette(c.accent ~= "auto" and color.hex(c.accent) or system.color or accent.fallback)
    draw.font = c.font ~= "auto" and c.font or system.font or mp.get_property("osd-font", "sans-serif")
    layout_key = nil
    publish()
    wake()
end

local function read_accent()
    accent.read(function(found, font)
        system.color, system.font = found, font
        apply_look()
    end)
end

local function resize()
    local w, h = mp.get_osd_size()
    if not w or w < 1 then return end
    W, H = w, h
    HIDPI = state["display-hidpi-scale"] or 1
    S = clamp(W / HIDPI / 1000, 1, 1.2) * HIDPI * c.size / 100
    publish()
    wake()
end

local function read_config()
    local text = ""
    local file = io.open(conf, "r")
    if file then
        text = file:read("*a")
        file:close()
    end
    local errors
    c, errors = config.parse(text)
    for _, problem in ipairs(errors) do msg.warn(problem) end
    if #errors > 0 then mp.osd_message("expressive-osc.conf\n" .. table.concat(errors, "\n"), 4 + 2 * #errors) end
    close_menu()
    build()
    bind_keys()
    mp.set_property_native("user-data/expressive-osc/skip", next(c.skip) ~= nil)
    resize()
    apply_look()
end

local function check_files()
    -- A failed script can leave its last mouse capture behind.
    if panel then
        local _, gone = mp.command_native({ "script-message-to", panel.name, "expressive-ping" })
        if gone then mp.set_property_native("user-data/expressive-osc/panel", false) end
    end
    local info = utils.file_info(conf)
    local now = info and info.mtime .. ":" .. info.size or "none"
    if now ~= conf_stamp then
        conf_stamp = now
        read_config()
    end
    if accent.changed() then read_accent() end
end

function items.all_buttons(buttons)
    for name in pairs(items.all) do if name:match("^button%-") then items.all[name] = nil end end
    for name, button in pairs(buttons) do
        local item = { act = function() mp.command(button.command) end }
        if draw.icons[button.label] then item.icon = button.label else item.text = function() return button.label end end
        items.all[name] = item
    end
end

items.setup(state, function(name) open_menu(name) end)

-- Events ---------------------------------------------------------------------

local function observe(name, kind, act)
    mp.observe_property(name, kind, function(_, new)
        state[name] = new
        if act then act(new) end
        if C then wake() end
    end)
end

check_files()
mp.add_periodic_timer(1, check_files)
if mp.get_property("platform") == "windows" then read_accent() end

for _, name in ipairs({ "fullscreen", "window-maximized", "shuffle" }) do observe(name, "bool") end
for _, name in ipairs({ "loop-file", "loop-playlist" }) do observe(name, "string") end
for _, name in ipairs({ "playlist", "track-list", "user-data/mpv-oped/section", "user-data/mpv/ytdl/json-subprocess-result" }) do observe(name, "native") end
observe("playlist-pos", "number")
observe("speed", "number")
local loaded_at = math.huge
local function show_volume()
    -- not for what the player itself sets while it opens a file
    if mp.get_time() > loaded_at + 0.3 then volume.stop = math.max(volume.stop, mp.get_time() + c["volume-time"]) end
end
observe("volume-max", "number")
observe("volume", "number", show_volume)
observe("mute", "bool", show_volume)
observe("duration", "number", update_chapters)
observe("chapter-list", "native", update_chapters)
observe("path", "string", function() items.file_changed() end)
observe("osd-dimensions", "native", resize)
observe("display-hidpi-scale", "number", resize)
observe("display-fps", "number", find_period)

local function update_title() state.title = mp.command_native({ "expand-text", mp.get_property("title", "${media-title}") }) end
observe("media-title", "string", update_title)
observe("title", "string", update_title)

local loaded = false
mp.observe_property("pause", "bool", function(_, paused)
    local changed = state.pause ~= nil and state.pause ~= paused
    state.pause = paused
    if mp.get_time() < (seek.touched or -1) + 0.15 then changed = false end
    if changed and loaded and not mp.get_property_bool("eof-reached") then fire_pulse() end
    wake()
end)

mp.register_event("file-loaded", function()
    loaded, loaded_at = true, mp.get_time()
    head:set(0)
    update_title()
    flash = mp.get_time() + 1.5
    wake(1.6)
end)
mp.register_event("end-file", function()
    loaded = false
    picture.old = true -- of another file
    if drag then stop_drag() end
    held, pressed, drag, volume.drag = false, nil, false, nil
    state.time = nil
    skip.section, skip.x0, skip.on, skip.shown = nil, nil, nil, nil
    skip.a = 0
    skip.p:set(0)
    skip.w:set(0)
    close_menu()
end)
mp.register_event("shutdown", function()
    mp.set_property_native("user-data/expressive-osc/ui", false)
    mp.del_property("user-data/expressive-osc")
    if picture.file then os.remove(picture.file) end
end)

local pointed = 0 -- when the pointer moved last
pointer = function(_, pos)
    if not pos then return end
    local inside = pos.hover or drag or volume.drag
    if panel and not held then
        local blocked = panel.held
        for _, area in ipairs(panel.areas) do blocked = blocked or in_hit(area, pos) end
        local on = blocked and pos.hover or panel.held
        if on ~= on_panel then
            on_panel = on
            wake()
        end
        if blocked and not mouse then return end
        inside = inside and not blocked
    end
    -- mpv says 0, 0 before the pointer has ever been in the window
    if inside and (mouse or pos.x ~= 0 or pos.y ~= 0) then
        local moved = not mouse or mouse.x ~= pos.x or mouse.y ~= pos.y
        mouse = { x = pos.x, y = pos.y, moved = moved }
    else
        mouse = nil
    end
    if drag and mouse then drag_to(timeline_time(mouse.x)) end
    -- Crossing the video cannot reveal anything this far from either edge.
    if mouse and #hits == 0 and not ticker:is_enabled() then
        local near = c.near * HIDPI
        if mouse.y > above() * S + near and mouse.y < H - (below() + 40) * S - near then return end
    end
    -- One that glides keeps the pictures coming: a new start is always a little late, and costs a paused mpv every other one.
    local now = mp.get_time()
    wake(now - pointed < 0.02 and 0.02 or nil, true)
    pointed = now
end
mp.observe_property("touch-pos", "native", function(_, points)
    local down = points ~= nil and #points > 0
    if down == finger.down then return end
    finger.on, finger.down, finger.lifted = true, down, mp.get_time()
    finger.timer:kill()
    if down then pointer(nil, mp.get_property_native("mouse-pos")) -- it may be the same place as before
    else finger.timer:resume() end
end)
mp.observe_property("mouse-pos", "native", function(_, pos)
    if finger.on and not finger.down and mp.get_time() > finger.lifted + 0.2 then
        finger.on = false
        finger.timer:kill()
    end
    pointer(nil, pos)
end)

mp.observe_property("user-data/expressive-osc/panel", "native", function(_, next_panel)
    if type(next_panel) ~= "table" or not next_panel.areas then next_panel = nil end
    if not next_panel and not panel then return end
    if next_panel and (not panel or next_panel.held) then
        close_menu()
        menu.h:set(0)
    end
    panel = next_panel
    on_panel = on_panel and panel ~= nil
    publish()
    pointer(nil, mp.get_property_native("mouse-pos"))
    wake()
end)

mp.register_script_message("thumbfast-info", function(json)
    local info = utils.parse_json(json)
    if type(info) == "table" and info.width and info.width > 0 then thumb.info = info end
end)

mp.register_script_message("seeked", function(step) seeked(tonumber(step) or 0) end)

mp.register_script_message("thumbfast-render", take_picture)

mp.register_script_message("menu", function(name)
    if items.menus[name or "menu"] then open_menu(name or "menu") end
end)

-- For other scripts. One place shows the messages of all, so that they replace each other.
local messages
mp.register_script_message("message", function(text, detail, seconds)
    if not text or text == "" or not C then return end
    messages = messages or assert(loadfile(mp.get_script_directory() .. "/ui.lua"))(mp.get_property_native("user-data/expressive-osc/ui"))
    messages.message(text, detail ~= "" and detail or nil, tonumber(seconds))
end)

local function script_menu(json)
    local wanted = utils.parse_json(json or "")
    if type(wanted) ~= "table" or type(wanted.items) ~= "table" then return mp.msg.error("a menu needs a title and items") end
    local list, longest = {}, 0
    for i, item in ipairs(wanted.items) do
        list[i] = { text = tostring(item.title or ""), hint = item.hint and tostring(item.hint), chosen = item.active, act = function()
            if type(item.value) == "table" then mp.commandv(unpack(item.value)) elseif item.value then mp.command(item.value) end
        end }
        longest = math.max(longest, #list[i].text:gsub("[\128-\191]", ""))
    end
    -- as wide as its longest row, by the count of letters: measuring hundreds takes seconds
    return { name = tostring(wanted.title or ""), wide = clamp(longest * 6.5 + 110, 380, 620), list = list }, "script:" .. tostring(wanted.title)
end

mp.register_script_message("open-menu", function(json)
    local data, name = script_menu(json)
    if not data then return end
    items.menus[name] = function() return data end
    open_menu(name, { x0 = W / 2, height = 32 }) -- in the middle, above the timeline
end)

mp.register_script_message("update-menu", function(json)
    local data, name = script_menu(json)
    if not data or not menu.open or menu.name ~= name then return end
    local _, _, shown = menu_size()
    local picked, top = menu.rows[menu.at], menu.scroll.t
    local first = menu.query ~= "" and menu.at == 1 -- the first match, whichever that is
    if menu.query == "" and picked and picked.chosen and menu.at > top and menu.at <= top + shown then menu.away = false end -- came back

    local known = {}
    local function key(row) return row.text .. "\0" .. (row.hint or "") end
    for _, row in ipairs(menu.data.list) do known[key(row)] = row end
    for i, row in ipairs(data.list) do
        local old = known[key(row)]
        if old then -- keeps its springs
            known[key(row)] = nil
            old.chosen, old.act = row.chosen, row.act
            data.list[i] = old
        end
    end
    menu.data = data
    menu_filter()

    local chosen
    for i, row in ipairs(menu.rows) do
        if row == picked and not first then -- rows that came above it move nothing on the screen
            menu.scroll.x, menu.scroll.t = menu.scroll.x + i - menu.at, menu.scroll.t + i - menu.at
            menu.at = i
        end
        if row.chosen then chosen = i end
    end
    menu.scroll.t = clamp(menu.scroll.t, 0, math.max(0, #menu.rows - shown))
    if chosen and not menu.away then
        menu.at = chosen
        menu_reveal()
    end
    wake()
end)
