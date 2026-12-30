-- The accent color and the font of the desktop.

local mp = require "mp"
local utils = require "mp.utils"
local color = require "color"

local accent = { fallback = { 0xd0 / 255, 0xbc / 255, 1 } } -- the violet that Material starts from

local windows = mp.get_property("platform") == "windows"
local mac = mp.get_property("platform") == "darwin"
local home = os.getenv("XDG_CONFIG_HOME")
if not home or home == "" then home = (os.getenv("HOME") or "") .. "/.config" end
local file = home .. "/kdeglobals"
local stamp = false -- so that the first look counts as a change, also without that file

local function read_kde()
    local handle = io.open(file, "r")
    if not handle then return end
    local group, found, font
    for line in handle:lines() do
        group = line:match("^%[(.-)%]%s*$") or group
        if group == "Colors:View" then
            local r, g, b = line:match("^DecorationFocus=(%d+),(%d+),(%d+)")
            if r then found = { r / 255, g / 255, b / 255 } end
        elseif group == "General" then
            font = line:match("^font=([^,]+)") or font
        end
    end
    handle:close()
    return found, font
end

-- What macOS calls its accent colors. Nothing is stored for the default, which is blue.
local MAC = { [-1] = "8c8c8c", [0] = "ff5257", "f7821b", "ffc600", "62ba46", "007aff", "a550a7", "f74f9e" }

-- The setting that GNOME and other desktops share: three numbers from 0 to 1, anything else means none.
local function portal_color(text)
    local rgb = {}
    for n in text:gmatch("%-?%d+%.?%d*[eE]?[+-]?%d*") do rgb[#rgb + 1] = tonumber(n) end
    for i = 1, 3 do if not rgb[i] or rgb[i] < 0 or rgb[i] > 1 then return end end
    return rgb
end

local function run(args, callback)
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true, args = args },
        function(_, result) callback(result and result.status == 0 and result.stdout or "") end)
end

-- Calls back with a color, or nil, and a font, or nil.
function accent.read(callback)
    if windows then
        -- by its full path: Windows looks into the current folder first, which may be that of a video
        run({ (os.getenv("SystemRoot") or "C:\\Windows") .. "\\System32\\reg.exe", "query", "HKCU\\Software\\Microsoft\\Windows\\DWM", "/v", "AccentColor" }, function(text)
            local b, g, r = text:match("0x%x%x(%x%x)(%x%x)(%x%x)")
            callback(r and { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }, "Segoe UI")
        end)
    elseif mac then
        run({ "/usr/bin/defaults", "read", "-g", "AppleAccentColor" }, function(text) callback(color.hex(MAC[tonumber(text)] or MAC[4])) end)
    else
        local found, font = read_kde()
        if found then return callback(found, font) end
        run({ "gdbus", "call", "--session", "--timeout", "3", "--dest", "org.freedesktop.portal.Desktop",
            "--object-path", "/org/freedesktop/portal/desktop", "--method", "org.freedesktop.portal.Settings.ReadOne",
            "org.freedesktop.appearance", "accent-color" }, function(text) callback(portal_color(text), font) end)
    end
end

-- Whether the desktop changed its colors since the last time.
function accent.changed()
    if windows then return false end
    local info = utils.file_info(file)
    local now = info and info.mtime .. ":" .. info.size
    local changed = now ~= stamp
    stamp = now
    return changed
end

return accent
