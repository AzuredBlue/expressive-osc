-- The accent color and the font of the desktop.

local mp = require "mp"
local utils = require "mp.utils"

local accent = { fallback = { 0xd0 / 255, 0xbc / 255, 1 } } -- the violet that Material starts from

local windows = mp.get_property("platform") == "windows"
local home = os.getenv("XDG_CONFIG_HOME")
if not home or home == "" then home = (os.getenv("HOME") or "") .. "/.config" end
local file = home .. "/kdeglobals"
local stamp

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

-- Calls back with a color, or nil, and a font, or nil.
function accent.read(callback)
    if windows then
        mp.command_native_async({
            name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
            -- by its full path: Windows looks into the current folder first, which may be that of a video
            args = { (os.getenv("SystemRoot") or "C:\\Windows") .. "\\System32\\reg.exe", "query", "HKCU\\Software\\Microsoft\\Windows\\DWM", "/v", "AccentColor" },
        }, function(_, result)
            local b, g, r = (result and result.stdout or ""):match("0x%x%x(%x%x)(%x%x)(%x%x)")
            callback(r and { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }, "Segoe UI")
        end)
    else
        callback(read_kde())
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
