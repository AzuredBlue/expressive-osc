-- What people do with it.
local T = ...
local test, same = T.test, T.same

test("menu: opens before its button was ever drawn", function()
    local M = T.start()
    M.message("menu", "subtitles")
    M.run(1)
    assert(M.layers[53]:find("Language 2"), "no menu")
    M.key("DOWN")
    M.key("ENTER")
    M.run(1)
    same(M.props.sid, 2, "the row below the chosen one")
    same(M.layers[53], "", "the menu after a choice")
end)

test("menu of a script: follows the active row, unless someone looks elsewhere", function()
    local M = T.start()
    local function send(command, active, count, from)
        local list = {}
        for i = from or 1, count or 30 do list[#list + 1] = { title = "Line " .. i, active = i == active, value = { "script-message", "picked", tostring(i) } } end
        M.message(command, M.mp.utils.format_json({ title = "lines", items = list }))
        M.run(1)
    end
    local function picked()
        M.key("ENTER")
        M.run(1)
        for i = #M.ran, 1, -1 do if M.ran[i][2] == "picked" then return M.ran[i][3] end end
    end
    send("update-menu", 3)
    same(M.layers[53], "", "an update opens nothing")
    send("open-menu", 3)
    send("update-menu", 20, 40)
    assert(M.layers[53]:find("Line 20"), "the active row is out of sight")
    same(picked(), "20", "followed")
    send("open-menu", 3)
    M.key("DOWN")
    send("update-menu", 20)
    same(picked(), "4", "the row someone chose")
    send("open-menu", 25, 40, 21)
    M.key("DOWN")
    send("update-menu", 25, 40)
    assert(M.layers[53]:find("Line 26"), "rows that came above moved the list")
    same(picked(), "26", "the same row, with more above it")
    send("open-menu", 20)
    for i = 21, 26 do
        M.mouse(960, 800 + i)
        M.run(0.1)
        send("update-menu", i)
        assert(M.layers[53]:find("Line " .. i), "a pointer on the list holds it")
    end
    same(picked(), "26", "followed under the pointer")
    M.mouse(300, 500)
    send("open-menu", 3)
    for _ = 1, 6 do M.key("WHEEL_DOWN") end
    send("update-menu", 4)
    assert(M.layers[53]:find("Line 9") and not M.layers[53]:find("Line 4"), "scrolled back")
    same(picked(), "3", "after scrolling")
end)

test("menu of a script: wide enough for long lines", function()
    local M = T.start()
    local long = "In the midst of everything, I could not find the time to ask."
    M.message("open-menu", M.mp.utils.format_json({ title = "lines", items = { { title = long, hint = "14:17", active = true } } }))
    M.run(1)
    assert(M.layers[53]:find("}" .. long, 1, true), "cut off")
end)

test("title and chapters cannot run commands", function()
    local evil = "A\1` ; quit 1 ; ignore `\1 ' ; quit 2 ; ' \" ; quit 3 ; \""
    local M = T.start({ props = { ["media-title"] = evil, ["chapter-list"] = { { time = 0, title = evil }, { time = 700, title = evil } } } })
    for _, at in ipairs({ { 700, 995 }, { 900, 1048 }, { 200, 20 } }) do
        M.mouse(at[1], at[2])
        M.run(1)
    end
    M.message("message", evil, evil)
    M.message("menu", "chapter")
    M.run(1)
    for _, command in ipairs(M.ran) do error("ran " .. table.concat(command, " ")) end
end)

test("mouse: a press moves the window beside the controls, and pauses on the button", function()
    local M = T.start()
    M.mouse(900, 500)
    M.run(0.5)
    same(M.button("down"), false, "a press on the video is ours")
    M.mouse(60, 995)
    M.run(1)
    same(M.button("down"), true, "a press on the button is ours")
    M.button("up")
    M.run(0.1)
    same(M.props.pause, true, "pause")
    M.mouse(900, 500)
    M.run(1)
    same(M.button("down"), false, "a press on the video is ours afterwards")
end)

test("mouse: dragging on the timeline seeks, and plays on", function()
    local M = T.start()
    M.mouse(500, 1048)
    M.run(1)
    M.button("down")
    for x = 500, 1200, 10 do M.mouse(x, 1048) M.run(0.01) end
    same(M.props.pause, true, "paused while dragging")
    M.button("up")
    M.run(0.2)
    same(M.props.pause, false, "paused afterwards")
    assert(math.abs(M.props["time-pos"] - (1200 - 26.4) / (1920 - 52.8) * 1420) < 3, "at " .. M.props["time-pos"])
end)

test("touch: a tap counts where the finger is, not where the one before was", function()
    local M = T.start()
    M.tap(60, 995) -- nothing is there yet: it only opens the controls
    M.run(1.5)
    same(M.props.pause, false, "pause after the first tap")
    M.tap(60, 995)
    M.run(1.5)
    same(M.props.pause, true, "pause after a tap on the button")
    M.tap(960, 1048)
    M.run(1.5)
    assert(math.abs(M.props["time-pos"] - 710) < 3, "a tap in the middle of the timeline goes to " .. M.props["time-pos"])
    M.tap(60, 995)
    M.run(1.5)
    assert(math.abs(M.props["time-pos"] - 710) < 5, "a tap on the button goes to " .. M.props["time-pos"])
    same(M.props.pause, false, "pause after another tap on the button")
    M.tap(900, 500)
    M.run(1.5)
    same(M.layers[50], "", "the buttons after a tap on the video")
end)

test("touch: a tap between two buttons does not cost the next one", function()
    local M = T.start()
    M.tap(60, 995)
    M.run(1.5)
    M.tap(700, 995)
    M.run(1)
    M.tap(60, 995)
    M.run(1)
    same(M.props.pause, true, "pause after a tap on the button")
end)

test("touch: the controls leave after a tap, and the same place opens them again", function()
    local M = T.start()
    M.tap(60, 995)
    M.run(2)
    assert(M.layers[50] ~= "", "no buttons after a tap")
    M.run(3)
    same(M.layers[50], "", "the buttons some seconds after a tap")
    M.tap(60, 995)
    M.run(1.5)
    assert(M.layers[50] ~= "", "no buttons after a second tap at the same place")
end)

test("touch: a mouse that rests still keeps the controls", function()
    local M = T.start()
    M.tap(60, 995)
    M.run(1)
    M.mouse(300, 995)
    M.run(6)
    assert(M.layers[50] ~= "", "no buttons under a mouse at rest")
end)

-- Everything at random. Any error of the script, or a number that is none, fails the test. In the end motion must stop.
local function use(seed, seconds)
    math.randomseed(seed)
    local function R(a, b) return math.random(a, b) end
    local M = T.start({ late = 0.004, props = { fullscreen = seed % 2 == 0 }, conf = ({ "", "timeline=top\nwave=yes\nvolume=left\nprogress-line=always",
        "timeline=above-buttons\nvolume=top\nsize=140\ntop-center=chapter remaining\nbottom-center=quality", "timeline=no\nvolume=no\nseek-hint=no\nskip=" })[seed % 4 + 1] })
    M.message("thumbfast-info", M.mp.utils.format_json({ width = 200, height = 112, scale_factor = 1, disabled = false, available = true }))
    local W, H, x, y, vx, vy = 1920, 1080, 900, 500, 0, 0
    local acts = {
        function() x, y = R(0, W), H - R(0, 110) end, function() x, y = R(0, W), R(0, 60) end, function() x, y = R(0, W), R(0, H) end,
        function() vx, vy = R(-20, 20), 0 end, function() vx, vy = R(-9, 9), R(-9, 9) end, function() vx, vy = 0, 0 end,
        function() M.set("pause", not M.props.pause) end,
        function() M.set("fullscreen", not M.props.fullscreen) end,
        function() M.key(({ "RIGHT", "LEFT", "0", "9", "UP", "DOWN", "m", "ESC", "ENTER", "WHEEL_UP", "WHEEL_DOWN", "BS" })[R(1, 12)]) end,
        function() M.key("ANY_UNICODE", ({ "a", "1", "é", "\\" })[R(1, 4)]) end,
        function() M.button("down") vx = R(-15, 15) M.at(R(1, 60) / 100, function() M.button("up") end) end,
        function() M.button("down") M.button("up") end,
        function() M.button("up") end,
        function() M.message("menu", ({ "subtitles", "audio", "playlist", "chapter", "quality", "menu", "nothing" })[R(1, 7)]) end,
        function() M.message("message", ("Text with 'quotes' {\\an8} \1 %d "):format(R(1, 99)):rep(R(1, 9)), "a detail") end,
        function() M.mp.commandv("seek", R(0, 100), "absolute-percent") end,
        function() M.set("speed", ({ 0.5, 1, 1, 2, 4 })[R(1, 5)]) end,
        function() W, H = R(300, 2600), R(200, 1500) M.size(W, H) end,
        function() M.set("display-fps", ({ 24, 60, 144, 180 })[R(1, 4)]) end,
        function() M.set("duration", ({ 0, 3, 1420, 20000 })[R(1, 4)]) end,
        function() M.set("chapter-list", ({ {}, { { time = 0 } }, { { time = 0, title = "Opening" }, { time = 1, title = "" }, { time = 900, title = "Ending" } } })[R(1, 3)]) end,
        function() M.set("track-list", R(1, 2) == 1 and {} or { { type = "sub", id = 1, title = "One" }, { type = "audio", id = 1 }, { type = "audio", id = 2 } }) end,
        function()
            M.event("end-file")
            M.props["time-pos"] = nil
            M.at(0.1, function() M.props["time-pos"] = 0 M.set("path", "/nowhere/Episode 07.mkv") M.event("file-loaded") M.event("playback-restart") end)
        end,
    }
    for _ = 1, seconds / 0.09 do
        acts[R(1, #acts)]()
        for _ = 1, 9 do
            x, y = x + vx, y + vy
            if x < 0 or x > W then vx = -vx end
            if y < 0 or y > H then vy = -vy end
            M.mouse(math.floor(x), math.floor(y), x < 0 or x > W or y < 0 or y > H)
            M.run(0.01)
        end
    end
    M.button("up")
    M.key("ESC")
    M.set("pause", true)
    M.mouse(math.floor(W / 2), math.floor(H / 2), true)
    M.run(12)
    local sent = M.sent
    M.run(3)
    same(M.sent, sent, "layers sent at rest")
end
for seed = 1, 8 do test("random use, seed " .. seed, function() use(seed, 20) end) end
