-- The examples of the README, word for word.
local T = ...
local test, same = T.test, T.same

local file = assert(io.open(T.here .. "/../README.md"))
local readme = file:read("*a")
file:close()
local function block(start) -- the lines that are indented by four, from this one on
    local text = assert(readme:match("\n(    " .. start:gsub("%p", "%%%0") .. ".-)\n\n"), "not in the README: " .. start)
    return (text:gsub("^    ", ""):gsub("\n    ", "\n"))
end
local examples = {}
for code in readme:gmatch("```lua\n(.-)```") do examples[#examples + 1] = code end
local function example(M, start)
    for _, code in ipairs(examples) do
        if code:find(start, 1, true) == 1 then
            return assert(loadstring(code, "the example"))
                and setfenv(loadstring(code), setmetatable({ mp = M.mp, utils = M.mp.utils }, { __index = _G }))()
        end
    end
    error("not in the README: " .. start)
end

test("README: the settings", function()
    local M = T.start({ conf = block("top-center=elapsed") })
    same(M.said, nil, "a mistake")
    M.mouse(960, 20)
    M.run(1)
    assert(M.layers[50]:find("}0?5:%d%d"), "no clock at the top")
end)

test("README: the keys for menus", function()
    for line in block("m script-message-to"):gmatch("[^\n]+") do
        local M = T.start()
        M.mp.command((line:match("^%S+ (.*)$")))
        M.run(1)
        assert(M.layers[53]:find("Type to search", 1, true), "no menu from: " .. line)
    end
    for _, name in ipairs({ "playlist", "chapter", "subtitles", "audio", "video", "quality" }) do
        assert(readme:find("`" .. name .. "`", 1, true), name .. " is not in the README")
        local M = T.start()
        M.message("menu", name)
        M.run(1)
        assert(M.layers[53]:find("Type to search", 1, true), "no menu: " .. name)
    end
end)

test("README: a message", function()
    local M = T.start()
    example(M, "if not mp.commandv(\"script-message-to\"")
    M.run(1)
    assert(M.layers[54]:find("}Saved", 1, true) and M.layers[54]:find("}2/5", 1, true), "no message")
    same(M.said, nil, "the message of mpv")
    M.run(2.5)
    same(M.layers[54], "", "the message after its time")
end)

test("README: a menu", function()
    local M = T.start()
    example(M, "mp.commandv(\"script-message-to\", \"expressive_osc\", \"open-menu\"")
    M.run(1)
    assert(M.layers[53]:find("}Fast", 1, true) and M.layers[53]:find("}1.5x", 1, true), "no menu")
    M.key("ENTER")
    M.run(0.5)
    same(M.props.speed, 1)
end)

test("README: a panel", function()
    local M = T.start()
    example(M, "local theme = mp.get_property_native")
    M.run(1)
    assert(M.layers[54]:find("}Hello", 1, true), "no panel")
end)
