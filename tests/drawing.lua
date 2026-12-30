-- What is sent to mpv.
local T = ...
local test, same = T.test, T.same

-- A visit to everything, as text.
local function visit()
    local M = T.start({ props = { fullscreen = false } })
    local all, layers = {}, { 50, 51, 52, 53 }
    for _, act in ipairs({
        function() end, function() M.mouse(700, 995) end, function() M.mouse(900, 1048) end, function() M.message("menu", "subtitles") end,
        function() M.message("menu", "subtitles") M.set("volume", 90) end, function() M.props["time-pos"] = 80 end,
    }) do
        act()
        for _ = 1, 12 do
            M.run(0.05)
            for _, z in ipairs(layers) do all[#all + 1] = M.layers[z] or "" end
        end
    end
    return table.concat(all, "\n")
end

-- Lua gives its tables another order in every process.
if os.getenv("EXPRESSIVE_OSC_VISIT") then
    io.write(visit())
    os.exit(0)
end
test("drawing: the same picture is the same text in every run", function()
    local first
    for _ = 1, 6 do
        local run = assert(io.popen(("EXPRESSIVE_OSC_VISIT=1 '%s' '%s/run.lua' '%s'"):format(T.luajit, T.here, T.source)))
        local text = run:read("*a")
        run:close()
        assert(#text > 10000, "nothing was drawn")
        first = first or text
        assert(text == first, "another text")
    end
end)

-- The menu on its way is one large shape in four corners, each cut in the middle. Where a shape ends before the cut, or
-- its other round corners begin, there is a hole.
local function holes(M, S)
    local corners = 0
    for event in (M.layers[53] or ""):gmatch("[^\n]+") do
        local px, py = event:match("\\pos%(([-%d.]+),([-%d.]+)%)")
        local x0, y0, x1, y1, path = event:match("\\clip%(([-%d.]+),([-%d.]+),([-%d.]+),([-%d.]+)%)[^}]*}(m .*)")
        if path and (tonumber(x0) == -999 or tonumber(x1) == 99999) then
            corners = corners + 1
            local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
            for x, y in path:gmatch("(-?%d+) (-?%d+)") do
                x, y = px + x / 16, py + y / 16
                left, right, top, bottom = math.min(left, x), math.max(right, x), math.min(top, y), math.max(bottom, y)
            end
            local r = 20 * S - 1
            assert(tonumber(x0) ~= -999 or right - r >= tonumber(x1), "a hole right of the middle")
            assert(tonumber(x1) ~= 99999 or left + r <= tonumber(x0), "a hole left of the middle")
            assert(tonumber(y0) ~= -999 or bottom - r >= tonumber(y1), "a hole below the middle")
            assert(tonumber(y1) ~= 99999 or top + r <= tonumber(y0), "a hole above the middle")
        end
    end
    return corners
end

local function watch(M, seconds)
    local corners = 0
    for _ = 1, seconds / 0.006 do
        M.run(0.006)
        corners = corners + holes(M, M.props["user-data/expressive-osc/ui"].scale)
    end
    assert(corners > 0, "the menu did not grow")
end

test("menu: no hole while it opens, and shrinks as one types", function()
    local M = T.start()
    M.mouse(1500, 700)
    M.message("menu", "subtitles")
    watch(M, 1)
    M.key("ANY_UNICODE", "3") -- two of fifteen rows are left
    watch(M, 1)
    M.key("BS")
    watch(M, 1)
end)

test("menu: no hole when it is open on the way to a display with a smaller scale", function()
    local M = T.start({ w = 3840, h = 2160, props = { ["display-hidpi-scale"] = 2 } })
    M.message("menu", "playlist")
    M.run(1)
    M.set("display-hidpi-scale", 1)
    M.size(1000, 700)
    watch(M, 1)
end)

test("panel: nothing in it brings a second clip, of which only the last would count", function()
    local M = T.start()
    local kit = assert(loadfile(T.source .. "/ui.lua"))(M.props["user-data/expressive-osc/ui"])
    local value, row, seen = kit.spring(20, 900, 52), { chosen = true }, 0
    kit.panel(function(put, theme, _, _, dt, p)
        local C, S = theme.colors, theme.scale
        local x, y = theme.left * S, theme.top * S
        local inside, clip = kit.grow(put, C, S, x, y, 300 * S, 200 * S, p, 60 * S)
        local function emit(event) if event then put(clip .. event) end end
        kit.slider(emit, C, S, x + 60 * S, y + 10 * S, 217, value:step(dt), false, inside)
        kit.row(emit, C, S, row, true, false, true, true, x + 6 * S, y + 60 * S, 288 * S, inside, "", dt)
    end)
    value.t = 190
    for _ = 1, 100 do
        M.run(0.01)
        for event in (M.layers[54] or ""):gmatch("[^\n]+") do
            local _, clips = event:gsub("\\clip%(", "")
            assert(clips < 2, "two clips: " .. event)
            seen = seen + clips
        end
    end
    assert(seen > 0, "nothing was cut")
    kit.close()
    M.run(1)
end)

-- While it is paused, nothing draws by itself. After each change the layers must already hold what a new start of
-- drawing gives.
local function paused(place, y)
    test("paused, pointer " .. place .. ": nothing outdated stays", function()
        local M = T.start()
        local function check(what)
            M.run(2.5) -- the title of a new file stays for 1.5
            local before = {}
            for z = 50, 53 do before[z] = M.layers[z] or "" end
            M.set("shuffle", M.props.shuffle) -- wakes the controls
            M.run(0.5)
            for z = 50, 53 do assert(before[z] == (M.layers[z] or ""), what .. ": layer " .. z .. " was outdated") end
        end
        M.mouse(900, y)
        M.set("pause", true)
        check("pause")
        local P = M.props
        for _, change in ipairs({
            { "thumbfast comes late", function()
                M.message("thumbfast-info", M.mp.utils.format_json({ width = 200, height = 112, scale_factor = 1, disabled = false, available = true }))
            end },
            { "a step by one picture", function() P["time-pos"] = P["time-pos"] + 30 end }, -- mpv tells nobody
            { "another length", function() M.set("duration", 1500) end },
            { "chapters", function() M.set("chapter-list", { { time = 0, title = "A" }, { time = 700, title = "Ending" } }) end },
            { "tracks", function() M.set("track-list", { { type = "audio", id = 1, lang = "ja" }, { type = "sub", id = 1 } }) end },
            { "title", function() M.set("media-title", "Another") end },
            { "speed", function() M.set("speed", 1.5) end },
            { "volume", function() M.set("volume", 40) end },
            { "mute", function() M.set("mute", true) end },
            { "opening of another script", function()
                P["time-pos"] = 80
                M.set("user-data/mpv-oped/section", { kind = "op", start = 75, stop = 165, label = "SKIP OPENING" })
            end },
            { "no opening", function() M.set("user-data/mpv-oped/section", nil) end },
            { "a seek with a key", function() M.key("RIGHT") end },
            { "smaller window", function() M.size(1280, 720) end },
            { "larger window", function() M.size(1920, 1080) end },
            { "the file ends", function() M.event("end-file") P["time-pos"] = nil M.set("duration", nil) end },
            { "the next file", function()
                P["time-pos"] = 0
                M.set("path", "/nowhere/Episode 06.mkv")
                M.set("duration", 1300)
                M.event("file-loaded")
                M.event("playback-restart")
            end },
        }) do
            change[2]()
            check(change[1])
        end
    end)
end
paused("away", 500)
paused("on the buttons", 995)
paused("on the timeline", 1048)

-- How far the playhead goes from picture to picture of a clip of 3 seconds, in pixels.
local function steps(options, prepare)
    local M = T.start(options)
    M.set("duration", 3)
    M.props["time-pos"] = 0.3
    if prepare then prepare(M) end
    M.mouse(700, 995)
    M.run(1)
    local at, most, moved = nil, 0, 0
    for _ = 1, 100 do
        M.run(1 / 180)
        local x = tonumber(M.layers[52]:match("[^\n]*$"):match("\\pos%(([%d.]+)"))
        if at then most, moved = math.max(most, math.abs(x - at)), moved + x - at end
        at = x
    end
    return most, moved
end

test("timeline: the playhead of a short clip runs smoothly", function()
    local most, moved = steps({ hz = 180 })
    local way, even = 1876 / 3 * 99 / 180, 1876 / 3 / 24 -- 24 steps per second, like the pictures of a film
    assert(math.abs(moved - way) < 40, ("moved by %.0f instead of %.0f"):format(moved, way))
    assert(most < 1.3 * even, ("a step of %.1f, even would be %.1f"):format(most, even))
end)

test("timeline: the playhead of a short clip stands still while paused", function()
    local most = steps({ hz = 180 }, function(M) M.set("pause", true) end)
    same(most, 0)
end)

test("progress line: it runs smoothly in a short clip", function()
    local M = T.start({ hz = 180 })
    M.set("fullscreen", false)
    M.set("duration", 3)
    M.mouse(700, 500)
    M.props["time-pos"] = 0.3
    M.run(1)
    local seen, before = 0, nil
    for _ = 1, 90 do
        M.run(1 / 180)
        if M.layers[50] ~= before then seen, before = seen + 1, M.layers[50] end
    end
    assert(seen > 10 and seen < 16, seen .. " pictures in 90 refreshes, 12 are 24 per second")
end)

-- How many of the refreshes in one second bring a new picture of a layer.
local function pictures(M, layer)
    local seen, before = 0, nil
    for _ = 1, 180 do
        M.run(1 / 180)
        if M.layers[layer] ~= before then seen, before = seen + 1, M.layers[layer] end
    end
    return seen
end

test("wave: it creeps, so it is not drawn for every refresh", function()
    local M = T.start({ hz = 180, conf = "wave=yes\n" })
    M.mouse(700, 995)
    M.run(3)
    local seen = pictures(M, 52)
    assert(seen > 18 and seen < 32, seen .. " pictures in a second, 24 are enough")
end)
