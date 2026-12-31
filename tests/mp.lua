-- A stand-in for mpv with a clock of its own: as much of its Lua interface as the controls use, and nothing is drawn.
-- Returns a function that starts a new player. What the script does in it can be read from the table it returns:
--   layers   what each layer holds, by its z
--   ran      the commands that are not for drawing, as lists
--   sent     how many layers were sent

local function copy(t) local new = {} for k, v in pairs(t) do new[k] = v end return new end

-- What the player says about a file with everything the controls can show.
local function properties(W, H)
    local tracks = { { type = "video", id = 1, selected = true, ["demux-h"] = 1080 } }
    for i, lang in ipairs({ "ja", "en" }) do
        tracks[#tracks + 1] = { type = "audio", id = i, lang = lang, selected = i == 1, ["demux-channel-count"] = 2 }
    end
    for i = 1, 14 do
        tracks[#tracks + 1] = { type = "sub", id = i, title = "Language " .. i, lang = "xx", selected = i == 1, ["main-selection"] = 0 }
    end
    local bindings = {}
    for key, command in pairs({ RIGHT = "seek 5", LEFT = "seek -5", UP = "seek 60", DOWN = "seek -60", ["0"] = "add volume 2",
        ["9"] = "add volume -2", m = "cycle mute", SPACE = "cycle pause" }) do
        bindings[#bindings + 1] = { key = key, cmd = command, section = "default", priority = 0, is_weak = true }
    end
    return {
        platform = "linux", ["osd-font"] = "sans-serif", ["display-fps"] = 180, ["estimated-display-fps"] = 180,
        ["time-pos"] = 300, duration = 1420, speed = 1, pause = false, ["eof-reached"] = false,
        volume = 70, ["volume-max"] = 130, mute = false, fullscreen = true, ["window-maximized"] = false,
        shuffle = false, ["loop-file"] = "no", ["loop-playlist"] = "no",
        path = "/nowhere/Episode 05.mkv", ["media-title"] = "Episode 05", ["working-directory"] = "/",
        playlist = { { filename = "/nowhere/Episode 05.mkv", current = true } }, ["playlist-pos"] = 0,
        ["display-hidpi-scale"] = 1, ["osd-dimensions"] = { w = W, h = H }, ["mouse-pos"] = { x = 0, y = 0, hover = false },
        ["input-bindings"] = bindings, ["track-list"] = tracks,
        ["chapter-list"] = { { time = 0, title = "Intro" }, { time = 75, title = "Opening" }, { time = 165, title = "Part A" },
            { time = 640, title = "Part B" }, { time = 1290, title = "Ending" }, { time = 1380, title = "Preview" } },
    }
end

-- Every letter is half as wide as the text is high, and a capital 0.7 of it.
local function bounds(data)
    local an, x, y = tonumber(data:match("\\an(%d)")), data:match("\\pos%(([-%d.]+),([-%d.]+)%)")
    local size, text = tonumber(data:match("\\fs([%d.]+)")), data:gsub("%b{}", "")
    local _, letters = text:gsub("[^\128-\191]", "")
    local wide, tall = letters * size / 2, size * 0.7
    local x0 = x - (an - 1) % 3 / 2 * wide
    local y0 = y - (2 - math.floor((an - 1) / 3)) / 2 * size + (size - tall) / 2
    return { x0 = x0, y0 = y0, x1 = x0 + wide, y1 = y0 + tall }
end

-- options: hz, w, h, conf (the text of expressive-osc.conf), props, late (the most a timer comes late, in seconds),
-- subprocess (what other programs answer)
return function(source, options)
    options = options or {}
    local W, H = options.w or 1920, options.h or 1080
    local M = { now = 100, layers = {}, ran = {}, sent = 0, keys = {}, sections = {}, props = properties(W, H), source = source }
    for name, v in pairs(options.props or {}) do M.props[name] = v end
    if options.hz then M.props["display-fps"], M.props["estimated-display-fps"] = options.hz, options.hz end
    local mp, queue = {}, {}
    local function later(f) queue[#queue + 1] = f end

    -- Time
    local timers, made = {}, 0
    local Timer = {}
    Timer.__index = Timer
    function Timer:kill() timers[self] = nil end
    Timer.stop = Timer.kill
    function Timer:resume() if not timers[self] then timers[self], self.at = true, M.now + self.timeout end end
    function Timer:is_enabled() return timers[self] or false end
    local function timer(seconds, act, once)
        made = made + 1
        local new = setmetatable({ timeout = seconds, act = act, once = once, n = made }, Timer)
        new:resume()
        return new
    end
    function mp.add_timeout(seconds, act) return timer(seconds, act, true) end
    function mp.add_periodic_timer(seconds, act) return timer(seconds, act, false) end
    function mp.get_time() return M.now end
    function M.at(seconds, act) mp.add_timeout(seconds, act) end

    -- Properties, events, messages
    local observers, events, messages = {}, {}, {}
    local function get(name, default) local v = M.props[name] if v == nil then return default end return v end
    mp.get_property_native, mp.get_property_bool = get, get
    function mp.get_property_number(name, default) return tonumber(M.props[name]) or default end
    function mp.get_property(name, default) return tostring(get(name, default)) end
    function M.set(name, v)
        M.props[name] = v
        for _, o in ipairs(observers) do if o.name == name then later(function() o.act(name, M.props[name]) end) end end
    end
    mp.set_property, mp.set_property_native, mp.set_property_number, mp.set_property_bool = M.set, M.set, M.set, M.set
    mp.del_property = M.set
    function mp.observe_property(name, _, act)
        observers[#observers + 1] = { name = name, act = act }
        later(function() act(name, M.props[name]) end)
    end
    function mp.unobserve_property(act)
        for i = #observers, 1, -1 do if observers[i].act == act then table.remove(observers, i) end end
    end
    function mp.register_event(name, act) events[name] = events[name] or {} table.insert(events[name], act) end
    function M.event(name) for _, act in ipairs(events[name] or {}) do later(function() act({}) end) end end
    function mp.register_script_message(name, act) messages[name] = act end
    function M.message(name, ...)
        local a, n = { ... }, select("#", ...)
        later(function() if messages[name] then messages[name](unpack(a, 1, n)) end end)
    end

    -- Input. An area without a binding belongs to mpv: there a press moves the window.
    local bound, names = {}, {}
    for _, b in ipairs(M.props["input-bindings"]) do bound[b.key] = b.cmd end
    function mp.add_forced_key_binding(key, name, act) M.keys[key], names[name] = act, key end
    mp.add_key_binding = mp.add_forced_key_binding
    function mp.remove_key_binding(name) if names[name] then M.keys[names[name]], names[name] = nil, nil end end
    function mp.set_key_bindings(list, name) M.sections[name] = { up = list[1][2], down = list[1][3] } end
    function mp.set_mouse_area() end
    function mp.enable_key_bindings(name) M.sections[name].on = true end
    function mp.disable_key_bindings(name) M.sections[name].on = false end
    function M.key(key, text)
        later(function()
            if M.keys[key] then M.keys[key]({ event = "press", key_text = text }) elseif bound[key] then mp.command(bound[key]) end
        end)
    end
    function M.button(way) -- down or up: whether the controls got it
        local section = M.sections["expressive-click"]
        if section.on then later(section[way]) end
        return section.on or false
    end
    -- A finger: mpv makes a position and a press of it at once, and the press arrives first.
    function M.tap(x, y)
        M.props["mouse-pos"] = { x = x, y = y, hover = true }
        M.button("down")
        M.set("touch-pos", { { x = x, y = y, id = 1 } })
        M.mouse(x, y)
        M.at(0.08, function()
            M.button("up")
            M.set("touch-pos", {})
        end)
    end
    function M.mouse(x, y, outside) M.set("mouse-pos", { x = x, y = y, hover = not outside }) end
    function M.size(w, h) W, H = w, h M.set("osd-dimensions", { w = w, h = h }) end
    function mp.get_osd_size() return W, H, W / H end

    -- Commands
    local function layer(z, format, data, hidden)
        M.sent = M.sent + 1
        for event in data:gmatch("[^\n]+") do
            local tags = event:gsub("}[^{}\\]*$", "}") -- without the text
            assert(not tags:find("[ (,]%-?nan") and not tags:find("[ (,]%-?inf"), "not a number in what is drawn: " .. event)
        end
        M.layers[tonumber(z)] = format ~= "none" and not hidden and data or nil
    end
    local run = {}
    run["osd-overlay"] = function(id, format, data, _, _, z) layer(z or id, format, data) end
    run["overlay-add"] = function() end
    run["overlay-remove"] = run["overlay-add"]
    run.ignore = run["overlay-add"]
    function run.keybind(key, command) bound[key] = command end
    function run.set(name, v) M.set(name, tonumber(v) or v) end
    function run.add(name, by) M.set(name, (M.props[name] or 0) + by) end
    function run.cycle(name) M.set(name, not M.props[name]) end
    run["script-message-to"] = function(script, name, wanted, ...)
        if script == "expressive_osc" then return M.message(name, wanted, ...) end
        if script ~= "thumbfast" or name ~= "thumb" or M.busy then return end
        M.thumb, M.busy = M.thumb or os.tmpname(), true -- the same name for all, like thumbfast
        M.at(0.05, function()
            M.busy = false
            local file = assert(io.open(M.thumb .. ".bgra", "wb"))
            file:write(("\1\2\3\255"):rep(200 * 112))
            file:close()
            M.message("thumbfast-render", mp.utils.format_json({ width = 200, height = 112, scale_factor = 1, thumbnail = M.thumb, overlay_id = 42 }))
        end)
    end
    function run.seek(to, how)
        local time = tonumber(to)
        if not M.props["time-pos"] then return end
        if not (how or ""):find("absolute") then time = M.props["time-pos"] + time
        elseif how:find("percent") then time = time / 100 * M.props.duration end
        M.at(0.007, function()
            M.props["time-pos"] = math.max(0, math.min(M.props.duration or 0, time))
            M.event("playback-restart")
        end)
    end
    local PREFIX = { raw = true, async = true, ["no-osd"] = true }
    function mp.commandv(...)
        local a = { ... }
        for i = 1, select("#", ...) do a[i] = tostring(a[i]) end
        while PREFIX[a[1]] do table.remove(a, 1) end
        if a[1] == "script-message-to" and a[2] ~= "expressive_osc" and a[2] ~= "thumbfast" then return end
        if run[a[1]] then run[a[1]](unpack(a, 2)) else M.ran[#M.ran + 1] = a end
        return true
    end
    -- a list of commands with ; between them, in the quotes that mpv knows
    function mp.command(text)
        local a, i = {}, 1
        while i <= #text do
            local ch, stop = text:sub(i, i), nil
            if ch == " " then i = i + 1
            elseif ch == ";" then
                if a[1] then mp.commandv(unpack(a)) end
                a, i = {}, i + 1
            else
                if ch == "'" or ch == '"' then stop = ch elseif ch == "`" then i = i + 1 stop = text:sub(i, i) .. "`" end
                local from = stop and i + 1 or i
                local to = stop and assert(text:find(stop, from, true), "a quote does not end") or text:find("[ ;]", i) or #text + 1
                a[#a + 1], i = text:sub(from, to - 1), to + (stop and #stop or 0)
            end
        end
        if a[1] then mp.commandv(unpack(a)) end
    end
    function mp.command_native(a)
        if a[1] == "expand-path" then return "conf" end
        if a[1] == "expand-text" then return M.props["media-title"] end
        if a[1] == "escape-ass" then return (a[2]:gsub("\\", "\\\\"):gsub("{", "\\{")) end
        if a[1] then return mp.commandv(unpack(a)) end
        M.ran[#M.ran + 1] = a
    end
    function mp.command_native_async(a, done)
        if a.name ~= "subprocess" then return mp.command_native(a) end
        M.asked = a.args
        later(function() done(true, { status = options.subprocess and 0 or 1, stdout = options.subprocess or "" }) end)
    end
    function mp.create_osd_overlay()
        local overlay = { data = "", res_x = 0, res_y = 720, z = 0 }
        function overlay:update()
            if self.compute_bounds then return bounds(self.data) end
            layer(self.z, "ass-events", self.data, self.hidden)
        end
        function overlay:remove() layer(self.z, "none", "") end
        return overlay
    end

    function mp.get_script_name() return "expressive_osc" end
    function mp.get_script_directory() return source end
    function mp.osd_message(text) M.said = text end
    M.logged = {}
    local function log(...) M.logged[#M.logged + 1] = table.concat({ ... }, " ") end
    mp.msg = { warn = log, error = log, info = log, verbose = log, debug = log }
    local json = {} -- the text is only a name for the table: it never leaves the test
    mp.utils = {
        format_json = function(t) json[#json + 1] = t return "json " .. #json end,
        parse_json = function(text) return json[tonumber((text:match("^json (%d+)$")))] end,
        join_path = function(a, b) return b:sub(1, 1) == "/" and b or a:gsub("/$", "") .. "/" .. b end,
        split_path = function(path) return path:match("^(.-/?)([^/]*)$") end,
        readdir = function() local files = {} for i = 1, 12 do files[i] = ("Episode %02d.mkv"):format(i) end return files end,
        file_info = function(path)
            if path == "conf" then return options.conf and { size = #options.conf, mtime = 1 } end
            local file = io.open(path, "rb")
            if not file then return end
            local size = file:seek("end")
            file:close()
            return { size = size, mtime = 1 }
        end,
    }

    local function drain()
        local i = 1
        while queue[i] do queue[i]() i = i + 1 end
        for k = 1, i - 1 do queue[k] = nil end
    end
    local tick = M.now
    -- Lets so many seconds pass. While it plays, the time goes on with every picture of the video.
    function M.run(seconds)
        local stop = M.now + seconds
        drain()
        while true do
            local next_one, at = nil, stop
            for t in pairs(timers) do
                if t.at < at or t.at == at and next_one and t.n < next_one.n then next_one, at = t, t.at end
            end
            if tick < at then
                tick, M.now = tick + 1 / 24, math.max(M.now, tick)
                if not M.props.pause and M.props["time-pos"] then M.props["time-pos"] = M.props["time-pos"] + (M.props.speed or 1) / 24 end
            else
                M.now = math.max(M.now, at + (next_one and options.late and math.random() < 0.25 and math.random() * options.late or 0))
                if not next_one then return end
                if next_one.once then next_one:kill() else next_one.at = M.now + next_one.timeout end
                next_one.act()
            end
            drain()
        end
    end

    -- The modules of the script, as if nothing had been loaded before.
    for _, name in ipairs({ "accent", "color", "config", "draw", "items", "widgets" }) do package.loaded[name] = nil end
    package.loaded.mp, package.loaded["mp.msg"], package.loaded["mp.utils"] = mp, mp.msg, mp.utils
    M.mp = mp

    function M.start()
        local open = io.open
        io.open = function(path, ...) -- the config is not a file here
            if path ~= "conf" then return open(path, ...) end
            return options.conf and { read = function() return options.conf end, close = function() end }
        end
        local fine, problem = xpcall(function()
            assert(loadfile(source .. "/main.lua"))()
            M.run(0.3)
            M.event("file-loaded")
            M.run(3) -- the title shows at the start and leaves
        end, debug.traceback)
        io.open = open
        if not fine then error(problem, 0) end
        return M
    end
    function M.quit()
        M.event("shutdown")
        drain()
        if M.thumb then for _, ending in ipairs({ "", ".bgra", ".round" }) do os.remove(M.thumb .. ending) end end
    end
    return M
end
