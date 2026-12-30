-- What every word of the config shows and does.

local mp = require "mp"
local utils = require "mp.utils"

local items = {}
local state -- the observed properties, shared with main.lua

local function run(...) mp.command_native_async({ ... }, function() end) end

-- Files ----------------------------------------------------------------------

local MEDIA = {}
for extension in ("3gp avi flv m2ts m4v mkv mov mp4 mpeg mpg ogm ogv ts webm wmv aac flac m4a mka mp3 ogg opus wav"):gmatch("%S+") do
    MEDIA[extension] = true
end

local folder = {} -- the episodes next to the current file, for when there is no playlist

local function natural(name)
    return (name:lower():gsub("%d+", function(n) return ("%012d"):format(tonumber(n) or 0) end))
end

local function scan()
    local path = state.path
    if not path or path:match("^%a[%w+.-]+://") then folder = {} return end
    path = utils.join_path(mp.get_property("working-directory", ""), path)
    local directory, name = utils.split_path(path)
    if folder.directory ~= directory then
        folder = { directory = directory }
        for _, file in ipairs(utils.readdir(directory, "files") or {}) do
            if MEDIA[(file:match("%.([^.]+)$") or ""):lower()] and file:sub(1, 1) ~= "." then folder[#folder + 1] = file end
        end
        local keys = {}
        for _, file in ipairs(folder) do keys[file] = natural(file) end
        table.sort(folder, function(a, b) return keys[a] < keys[b] end)
    end
    folder.at = nil
    for i, file in ipairs(folder) do if file == name then folder.at = i end end
end

function items.file_changed()
    folder = {}
    scan()
end

local function uses_playlist() return #(state.playlist or {}) > 1 end

-- Position and length of the playlist, or of the folder without one.
local function position()
    if uses_playlist() then return (state["playlist-pos"] or 0) + 1, #state.playlist end
    return folder.at or 1, math.max(1, #folder)
end

local function open_from_folder(i)
    if folder[i] then mp.commandv("loadfile", utils.join_path(folder.directory, folder[i]), "replace") end
end

function items.go(step)
    if uses_playlist() then mp.commandv(step > 0 and "playlist-next" or "playlist-prev")
    elseif folder.at then open_from_folder(folder.at + step) end
end

-- Menus: a name and a list of { text, chosen, action } ------------------------

local function track_text(track)
    local parts = {}
    if track.title and track.title ~= "" then parts[#parts + 1] = track.title end
    if track.lang then parts[#parts + 1] = #parts > 0 and "(" .. track.lang .. ")" or track.lang end
    if #parts == 0 then parts[1] = "Track " .. track.id end
    if track.type == "audio" and track["demux-channel-count"] then
        local n = track["demux-channel-count"]
        parts[#parts + 1] = "· " .. (({ "mono", "stereo", [6] = "5.1", [8] = "7.1" })[n] or n .. " channels")
    elseif track.type == "video" and track["demux-h"] then
        parts[#parts + 1] = "· " .. track["demux-h"] .. "p"
    end
    if track.forced then parts[#parts + 1] = "· forced" end
    if track.external then parts[#parts + 1] = "· external" end
    return table.concat(parts, " ")
end

local function count(kind)
    local n = 0
    for _, track in ipairs(state["track-list"] or {}) do
        if track.type == kind and not track.albumart then n = n + 1 end
    end
    return n
end

local function track_menu(kind, property, name)
    return function()
        local list, any = {}, false
        for _, track in ipairs(state["track-list"] or {}) do
            if track.type == kind and not track.albumart then
                list[#list + 1] = {
                    text = track_text(track), chosen = track.selected and (kind ~= "sub" or track["main-selection"] ~= 1),
                    act = function() mp.set_property(property, track.id) end,
                }
                any = any or list[#list].chosen
            end
        end
        if kind ~= "video" then -- the first of the subtitles, of which there can be dozens
            table.insert(list, kind == "sub" and 1 or #list + 1, { text = "Off", chosen = not any, act = function() mp.set_property(property, "no") end })
        end
        return { name = name, list = list }
    end
end

local function chapter_time(t)
    return t >= 3600 and ("%d:%02d:%02d"):format(t / 3600, t / 60 % 60, t % 60) or ("%02d:%02d"):format(t / 60, t % 60)
end
items.time = function(t) return chapter_time(math.max(0, math.floor(t))) end

local HEIGHTS = { 2160, 1440, 1080, 720, 480, 360 }

local function is_stream() return (state.path or ""):match("^https?://") ~= nil and state["user-data/mpv/ytdl/json-subprocess-result"] ~= nil end

items.menus = {
    subtitles = track_menu("sub", "sid", "subtitles"),
    audio = track_menu("audio", "aid", "audio"),
    video = track_menu("video", "vid", "video tracks"),
    quality = function()
        local list, format = {}, mp.get_property("ytdl-format", "")
        for _, h in ipairs(HEIGHTS) do
            local wanted = ("bestvideo[height<=?%d]+bestaudio/best[height<=?%d]"):format(h, h)
            list[#list + 1] = { text = h .. "p", chosen = format == wanted, act = function()
                local time = mp.get_property_number("time-pos")
                mp.set_property("ytdl-format", wanted)
                mp.command_native({ name = "loadfile", url = state.path, flags = "replace",
                    options = time and state.duration and { start = tostring(time) } or {} })
            end }
        end
        return { name = "quality", list = list }
    end,
    playlist = function()
        local list = {}
        if uses_playlist() then
            for i, entry in ipairs(state.playlist) do
                local _, name = utils.split_path(entry.filename)
                list[i] = { text = entry.title or name, chosen = entry.current, act = function()
                    mp.commandv("playlist-play-index", i - 1)
                end }
            end
        else
            for i, file in ipairs(folder) do
                list[i] = { text = file, chosen = i == folder.at, act = function() open_from_folder(i) end }
            end
        end
        return { name = "episodes", wide = true, list = list }
    end,
    chapter = function()
        local list = {}
        local current = mp.get_property_number("chapter", -1)
        for i, chapter in ipairs(state["chapter-list"] or {}) do
            list[i] = { text = chapter_time(chapter.time) .. "  " .. ((chapter.title or "") ~= "" and chapter.title or "Chapter " .. i),
                chosen = i - 1 == current, act = function() mp.set_property_number("chapter", i - 1) end }
        end
        return { name = "chapters", list = list }
    end,
}

local open_menu -- set by main.lua
items.menus.menu = function()
    local list = {}
    local function add(text, act) list[#list + 1] = { text = text, act = act } end
    for _, entry in ipairs({ { "Episodes", "playlist" }, { "Chapters", "chapter" }, { "Subtitles", "subtitles" }, { "Audio", "audio" } }) do
        if #items.menus[entry[2]]().list > 0 then add(entry[1], function() open_menu(entry[2]) end) end
    end
    add("Screenshot", function() run("screenshot") end)
    add("Statistics", function() run("script-binding", "stats/display-stats-toggle") end)
    add("Key bindings", function() run("script-binding", "select/select-binding") end)
    local function show(path)
        local platform = mp.get_property("platform")
        run("run", platform == "windows" and (os.getenv("SystemRoot") or "C:\\Windows") .. "\\explorer.exe" or platform == "darwin" and "open" or "xdg-open", path)
    end
    if folder.directory then add("Open the folder", function() show(folder.directory) end) end
    add("Edit these controls", function() show(mp.command_native({ "expand-path", "~~/script-opts/expressive-osc.conf" })) end)
    return { name = "menu", list = list }
end

-- Whether there is an episode in that direction.
local function no_more(step) return function()
    local at, all = position()
    return (at + step < 1 or at + step > all) and not (uses_playlist() and (state["loop-playlist"] or "no") ~= "no")
end end

-- Items ----------------------------------------------------------------------

local function toggle(property) return function() run("cycle", property) end end

local function length(full)
    local item = { quiet = true, when = function() return state.duration end }
    item.act = function() full = not full end
    item.face = function() return full end
    item.text = function()
        if full then return items.time(state.duration) end
        return "−" .. items.time((state.duration - (state.time or 0)) / (state.speed or 1))
    end
    return item
end

function items.setup(shared, open)
    state, open_menu = shared, open
    items.all = {
        -- With more than one episode, the title opens their list.
        title = { title = true, menu = "playlist", tip = "Episodes", info = function() return select(2, position()) < 2 end,
            text = function() return state.title or "" end,
            count = function()
                local at, all = position()
                return all > 1 and at .. "/" .. all or ""
            end },
        -- Drawn by main.lua, because its bars fold into the triangle.
        play = { play = true },
        elapsed = { info = true, text = function() return items.time(state.time or 0) end },
        -- A click swaps what is left for the full length, and back.
        remaining = length(false),
        duration = length(true),
        chapter = { menu = true, tip = "Chapters", when = function() return #(state["chapter-list"] or {}) > 0 end,
            text = function() return items.chapter_name(state.time or 0) end },
        previous = { icon = "previous", tip = "Previous", off = no_more(-1), act = function() items.go(-1) end },
        playlist = { icon = "playlist", menu = true, tip = "Episodes", text = function()
            local at, all = position()
            return all > 1 and at .. "/" .. all or ""
        end },
        next = { icon = "next", tip = "Next", off = no_more(1), act = function() items.go(1) end },
        subtitles = { icon = "subtitles", menu = true, tip = "Subtitles" },
        audio = { icon = "audio", menu = true, tip = "Audio", when = function() return count("audio") > 1 end },
        video = { icon = "video", menu = true, tip = "Video track", when = function() return count("video") > 1 end },
        quality = { menu = true, tip = "Quality", when = is_stream, text = function()
            local height = mp.get_property("ytdl-format", ""):match("height<=%?(%d+)")
            return height and height .. "p" or "Best"
        end },
        fullscreen = { icon = function() return state.fullscreen and "window" or "fullscreen" end,
            tip = function() return state.fullscreen and "Leave fullscreen" or "Fullscreen" end, act = toggle("fullscreen") },
        menu = { icon = "menu", menu = true, tip = "Menu" },
        shuffle = { icon = "shuffle", tip = "Shuffle", on = function() return state.shuffle end, act = function()
            local on = not state.shuffle
            mp.set_property_bool("shuffle", on)
            run(on and "playlist-shuffle" or "playlist-unshuffle")
        end },
        ["loop-file"] = { icon = "loop-file", tip = "Loop this episode",
            on = function() return state["loop-file"] and state["loop-file"] ~= "no" end,
            act = function() run("cycle-values", "loop-file", "inf", "no") end },
        ["loop-playlist"] = { icon = "loop-playlist", tip = "Loop the playlist",
            on = function() return state["loop-playlist"] and state["loop-playlist"] ~= "no" end,
            act = function() run("cycle-values", "loop-playlist", "inf", "no") end },
        minimize = { icon = "minimize", tip = "Minimize", act = function() mp.set_property_bool("window-minimized", true) end },
        maximize = { icon = function() return (state.fullscreen or state["window-maximized"]) and "restore" or "maximize" end,
            tip = function() return (state.fullscreen or state["window-maximized"]) and "Restore" or "Maximize" end,
            act = function() run("cycle", state.fullscreen and "fullscreen" or "window-maximized") end },
        close = { icon = "close", tip = "Close", danger = true, act = function() run("quit") end },
    }
end

return items
