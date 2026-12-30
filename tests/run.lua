-- luajit tests/run.lua [SOURCE [NAME]]
-- Runs the controls in a stand-in for mpv. SOURCE is another folder with the script, for example of an older commit, and
-- NAME limits it to the tests with this in their name.

local here = arg[0]:match("^(.*)[/\\][^/\\]*$") or "."
local source, only = arg[1] or here .. "/..", arg[2]
package.path = source .. "/?.lua;" .. package.path

-- not the colors and settings of whoever runs this
local getenv = os.getenv
local environment = {}
function os.getenv(name)
    if name == "XDG_CONFIG_HOME" then return environment[name] or "/nowhere" end
    if name == "SystemRoot" then return environment[name] end
    return getenv(name)
end

local player = dofile(here .. "/mp.lua")
local T = { source = source, here = here, environment = environment, luajit = arg[-1] }
local open = {}
-- A player that has not started yet, for the parts of the script alone, and one with the controls in it.
function T.player(options) open[#open + 1] = player(source, options) return open[#open] end
function T.start(options) return T.player(options).start() end
function T.same(got, wanted, what)
    if got ~= wanted then error(("%s: %s instead of %s"):format(what or "wrong", tostring(got), tostring(wanted)), 2) end
end

local tests = {}
function T.test(name, run) tests[#tests + 1] = { name = name, run = run } end
for _, file in ipairs({ "settings", "motion", "drawing", "use", "readme" }) do assert(loadfile(here .. "/" .. file .. ".lua"))(T) end

local failed, ran = 0, 0
for _, test in ipairs(tests) do
    if not only or test.name:find(only, 1, true) then
        ran = ran + 1
        math.randomseed(1)
        for name in pairs(environment) do environment[name] = nil end
        local fine, problem = xpcall(test.run, debug.traceback)
        for i, M in ipairs(open) do pcall(M.quit) open[i] = nil end
        if not fine then failed = failed + 1 end
        print((fine and "ok    " or "FAIL  ") .. test.name .. (fine and "" or "\n" .. problem))
    end
end
print(("%d tests, %d failed"):format(ran, failed))
os.exit(failed == 0 and ran > 0 and 0 or 1)
