-- How time becomes motion.
local T = ...
local test, same = T.test, T.same

local function kit(options)
    local M = T.player(options)
    return dofile(T.source .. "/widgets.lua"), M
end

test("motion: uneven frames add up to the time that passed", function()
    for _, hz in ipairs({ 60, 120, 144, 180, 240 }) do
        local ui, period = kit(), 1 / hz
        local at, refresh, sum = 0, 0, 0
        for _ = 1, 2000 do
            refresh = refresh + (math.random() < 0.05 and 2 or 1)
            local now = refresh + (math.random() < 0.3 and math.random() * 0.9 or 0) -- a third is late
            local step = ui.steps((now - at) * period, period) / period
            assert(step > 0, "a step of nothing, by which others divide")
            at, sum = now, sum + step
            assert(math.abs(at - sum) < 2, ("%d Hz: off by %.1f refreshes"):format(hz, at - sum))
        end
    end
end)

test("motion: even frames make even steps", function()
    local ui, period, before = kit(), 1 / 180, 0
    ui.steps(1.7 * period, period)
    for i = 1, 500 do
        local jitter = (math.random() - 0.5) * 0.1
        local step = ui.steps((1 + jitter - before) * period, period) / period
        before = jitter
        if i > 2 then assert(math.abs(step - 1) < 1e-6, "a step of " .. step) end
    end
end)

test("motion: opening takes as long at every refresh rate, also with late frames", function()
    local function opening(options)
        math.randomseed(1)
        local M = T.start(options)
        local total = 0
        for _ = 1, 5 do
            M.mouse(700, 500)
            M.run(1.5)
            M.mouse(700, 995)
            local from, stop, before = M.now, 0, nil
            for _ = 1, 200 do
                M.run(0.005)
                local now = (M.layers[50] or ""):gsub("%d+:%d%d", "")
                if now ~= before then before, stop = now, M.now - from end
            end
            total = total + stop
        end
        return total / 5
    end
    local wanted = opening({ hz = 180 })
    assert(wanted > 0.3 and wanted < 0.9, "opening takes " .. wanted)
    for _, options in ipairs({ { hz = 60 }, { hz = 144 }, { hz = 180, late = 0.01 } }) do
        local took = opening(options)
        assert(math.abs(took - wanted) < 0.035, ("%d Hz%s: %.3f instead of %.3f s"):format(options.hz, options.late and " late" or "", took, wanted))
    end
end)

-- mpv's own estimate is the mean of a thousand pictures. This is what it says so many after a move from 180 to 60 Hz.
local function estimate(pictures) return 1000 / ((1000 - pictures) / 180 + pictures / 60) end
local function moved()
    local ui, M = kit({ hz = 180 })
    ui.period()
    M.props["display-fps"] = 60
    return function(pictures)
        M.props["estimated-display-fps"] = estimate(pictures)
        return math.floor(1 / ui.period() + 0.5)
    end
end

test("refresh rate: from 180 to 60 Hz while playing", function()
    local hz = moved()
    hz(0)
    -- the first hundredth of the way could still be chance, that is a tenth of a second
    for pictures = 6, 1000 do same(hz(pictures), 60, pictures .. " pictures later") end
end)

test("refresh rate: from 180 to 60 Hz while paused", function()
    local hz = moved()
    for _ = 1, 5 do same(hz(0), 60) end
end)

test("refresh rate: an estimate that had only begun to fall is not kept", function()
    local hz = moved()
    hz(0)
    hz(3)
    for _ = 1, 5 do same(hz(50), 60) end -- paused here
end)

test("refresh rate: paused right after the move from 180 to 60 Hz", function()
    local hz = moved()
    hz(0)
    for _ = 1, 5 do same(hz(3), 60) end
end)

test("refresh rate: a window that still touches the fast display", function()
    local ui, M = kit({ hz = 180 })
    ui.period()
    M.props["display-fps"] = 60
    local hz
    for _, estimate in ipairs({ 180, 179.9, 180.1, 180.1 }) do -- the last one paused
        M.props["estimated-display-fps"] = estimate
        hz = math.floor(1 / ui.period() + 0.5)
    end
    same(hz, 180)
end)

test("refresh rate: the slower one of two displays is not taken", function()
    local ui, M = kit({ hz = 60 })
    M.props["estimated-display-fps"] = 180
    same(math.floor(1 / ui.period() + 0.5), 180)
end)
