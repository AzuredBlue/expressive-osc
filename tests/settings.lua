-- The config, and the accent of the desktop.
local T = ...
local test, same = T.test, T.same

local function parse(text)
    T.player()
    return require("config").parse(text)
end
local function groups(place)
    local all = {}
    for i, group in ipairs(place) do all[i] = table.concat(group, " ") end
    return table.concat(all, " | ")
end
local function flat(v)
    if type(v) ~= "table" then return tostring(v) end
    local all = {}
    for key, one in pairs(v) do all[#all + 1] = tostring(key) .. "=" .. flat(one) end
    table.sort(all)
    return "{" .. table.concat(all, ",") .. "}"
end

test("config: the file in the repository has no mistakes and only repeats the defaults", function()
    local file = assert(io.open(T.here .. "/../expressive-osc.conf"))
    local text = file:read("*a")
    file:close()
    local shipped, errors = parse(text)
    same(table.concat(errors, "\n"), "", "errors")
    same(flat(shipped), flat((parse(""))), "settings")
end)

test("config: words, groups, comments and other names", function()
    local c, errors = parse("bottom-left = pause, time|subs # the left\r\nTOP_CENTER=chapter\naccent=#AABBCC # mine\nfont='A # B'\nskip=\nwave=yes\n")
    same(#errors, 0, "errors")
    same(groups(c["bottom-left"]), "play elapsed | subtitles")
    same(groups(c["top-center"]), "chapter")
    same(groups(c["bottom-right"]), "audio video quality | fullscreen", "a word that moved elsewhere")
    same(c.accent, "#aabbcc")
    same(c.font, "'A # B'")
    same(next(c.skip), nil)
    same(c.wave, "yes")
end)

test("config: mistakes are named with their line, and the rest still counts", function()
    local c, errors = parse("size=500\nnear=100\nbottom-left=elapsd\nvolum=left\nwave\nwave=yes\nwave=no\nbutton-a=camera\ntop-center=button-b")
    for i, wanted in ipairs({ "Line 1: size needs a number from 70 to 160.", "Line 3: there is no item called “elapsd”. Did you mean elapsed?",
        "Line 4: there is no setting called “volum”. Did you mean volume?", "Line 5: “wave” needs an = sign, like bottom-left=elapsed.",
        "Line 7: wave is also on line 6. This one wins.", "Line 8: write a button as icon or text | command, like camera | screenshot.",
        "button-b is in top-center, but no line says what it does, like button-b=camera | screenshot." }) do same(errors[i], wanted) end
    same(#errors, 7, "errors")
    same(c.size, 100)
    same(c.near, 100)
end)

test("config: a button of your own runs its command", function()
    local M = T.start({ conf = "bottom-center=button-shot\nbutton-shot=camera | screenshot window\nbottom-left=\nbottom-right=\n" })
    M.mouse(960, 995)
    M.run(1)
    same(M.button("down"), true, "the press is ours")
    M.button("up")
    M.run(0.1)
    same(table.concat(M.ran[#M.ran] or {}, " "), "screenshot window")
end)

local function accent(platform, answer, folder)
    T.environment.XDG_CONFIG_HOME = folder
    local M = T.player({ props = { platform = platform }, subprocess = answer })
    local rgb, font, asked
    require("accent").read(function(a, b) rgb, font, asked = a, b, true end)
    M.run(0.1)
    assert(asked, "no answer")
    return rgb and ("%02x%02x%02x"):format(rgb[1] * 255 + 0.5, rgb[2] * 255 + 0.5, rgb[3] * 255 + 0.5), font, M.asked
end

test("accent: Windows", function()
    local text = "\r\nHKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\DWM\r\n    AccentColor    REG_DWORD    0xffd47800\r\n\r\n"
    local rgb, font, asked = accent("windows", text)
    same(rgb, "0078d4")
    same(font, "Segoe UI")
    same(asked[1], "C:\\Windows\\System32\\reg.exe", "the program")
    same(accent("windows", nil), nil, "without the key")
end)

test("accent: macOS", function()
    same(accent("darwin", "5\n"), "a550a7", "purple")
    same(accent("darwin", "-1\n"), "8c8c8c", "graphite")
    same(accent("darwin", nil), "007aff", "nothing chosen")
end)

test("accent: KDE, and GNOME and others", function()
    local rgb, font, asked = accent("linux", nil, T.here .. "/kde")
    same(rgb, "3daee9")
    same(font, "Noto Sans")
    same(asked, nil, "a program was asked")
    same(accent("linux", "(<(0.20784313725490197, 0.51764705882352946, 0.89411764705882357)>,)\n"), "3584e4")
    same(accent("linux", "(<(-1.0, -1.0, -1.0)>,)\n"), nil, "no color chosen")
    same(accent("linux", nil), nil, "no such desktop")
end)
