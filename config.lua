-- Reads script-opts/expressive-osc.conf. mpv's own reader does not accept comments
-- after a value or keys it does not know, such as button-shot.

local config = {}

config.PLACES = { "top-left", "top-center", "top-right", "bottom-left", "bottom-center", "bottom-right" }
config.WORDS = {
    "title", "chapter", "elapsed", "remaining", "duration", "previous", "playlist", "next", "subtitles", "audio",
    "video", "quality", "fullscreen", "menu", "shuffle", "loop-file", "loop-playlist", "minimize", "maximize", "close",
}
local ALIAS = { prev = "previous", subs = "subtitles", subtitle = "subtitles", time = "elapsed", max = "maximize", min = "minimize" }
local LISTS = {
    ["timeline-shows"] = { "chapters", "opening", "ending", "thumbnail" },
    ["skip"] = { "opening", "ending" },
}
local CHOICES = {
    ["timeline"] = { "bottom", "above-buttons", "top", "no" },
    ["progress-line"] = { "window", "always", "no" },
    ["wave"] = { "yes", "no" },
    ["volume"] = { "right", "left", "top", "bottom", "no" },
    ["seek-hint"] = { "sides", "center", "no" },
}
local NUMBERS = {
    size = { 70, 160 }, near = { 20, 300 }, ["pulse-opacity"] = { 0, 100 },
    ["volume-time"] = { 0.2, 10 }, ["seek-hint-time"] = { 0.1, 5 }, ["seek-hint-opacity"] = { 10, 100 },
}

local function defaults()
    return {
        ["top-left"] = { { "previous", "next" }, { "title" } },
        ["top-center"] = {},
        ["top-right"] = { { "minimize", "maximize", "close" } },
        ["bottom-left"] = { { "elapsed", "remaining" } },
        ["bottom-center"] = {},
        ["bottom-right"] = { { "subtitles", "audio", "video", "quality" }, { "fullscreen" } },
        ["timeline-shows"] = { chapters = true, opening = true, ending = true, thumbnail = true },
        skip = { opening = true, ending = true },
        timeline = "bottom", ["progress-line"] = "window", wave = "no",
        accent = "auto", font = "auto", size = 100, near = 80, buttons = {},
        volume = "right", ["volume-time"] = 1.2, ["seek-hint"] = "sides", ["seek-hint-time"] = 0.35, ["seek-hint-opacity"] = 85, ["pulse-opacity"] = 72,
    }
end

local function has(list, word)
    for _, item in ipairs(list) do if item == word then return true end end
    return false
end

local function distance(a, b)
    local row = {}
    for j = 0, #b do row[j] = j end
    for i = 1, #a do
        local diagonal = row[0]
        row[0] = i
        for j = 1, #b do
            local cost = a:byte(i) == b:byte(j) and 0 or 1
            diagonal, row[j] = row[j], math.min(row[j] + 1, row[j - 1] + 1, diagonal + cost)
        end
    end
    return row[#b]
end

-- " Did you mean audio?", or the list of what is possible.
local function hint(word, list)
    local best, least
    for _, item in ipairs(list) do
        local d = distance(word, item)
        if not least or d < least then best, least = item, d end
    end
    if least and least <= math.max(2, #word * 0.4) then return " Did you mean " .. best .. "?" end
    return " Use: " .. table.concat(list, ", ") .. "."
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- A # after a space starts a comment, except in quotes and as the first thing of a color.
local function without_comment(value, color)
    local quote
    for i = 1, #value do
        local c = value:sub(i, i)
        if quote then
            if c == quote then quote = nil end
        elseif c == '"' or c == "'" then
            quote = c
        elseif c == "#" and i > 1 and value:sub(i - 1, i - 1):match("%s") then
            local is_color = color and trim(value:sub(1, i - 1)) == "" and value:match("^#%x%x%x%x%x%x", i)
            if not is_color then return value:sub(1, i - 1) end
        end
    end
    return value
end

function config.parse(text)
    local c, errors, seen, written = defaults(), {}, {}, {}
    local keys = { "accent", "font", "size", "near", "timeline", "timeline-shows", "progress-line", "skip", "wave",
        "volume", "volume-time", "seek-hint", "seek-hint-time", "seek-hint-opacity", "pulse-opacity" }
    for _, place in ipairs(config.PLACES) do keys[#keys + 1] = place end

    local n = 0
    for raw in (text .. "\n"):gmatch("(.-)\r?\n") do
        n = n + 1
        local line = trim(raw)
        local function problem(...) errors[#errors + 1] = ("Line %d: "):format(n) .. string.format(...) end
        if line ~= "" and line:sub(1, 1) ~= "#" then
            local key, value = line:match("^([^=]-)%s*=(.*)$")
            if not key then
                problem("“%s” needs an = sign, like bottom-left=elapsed.", line)
            else
                key = key:lower():gsub("_", "-")
                value = trim(without_comment(value, key == "accent"))
                if seen[key] then problem("%s is also on line %d. This one wins.", key, seen[key]) end
                seen[key] = n
                local low = value:lower()
                if key:match("^button%-[%w-]+$") then
                    local label, command = value:match("^(.-)|(.*)$")
                    c.buttons[key] = nil
                    if label and trim(label) ~= "" and trim(command) ~= "" then
                        c.buttons[key] = { label = trim(label), command = trim(command) }
                    elseif value ~= "" then
                        problem("write a button as icon or text | command, like camera | screenshot.")
                    end
                elseif not has(keys, key) then
                    problem("there is no setting called “%s”.%s", key, hint(key, keys))
                elseif key == "accent" then
                    if low:match("^#?%x%x%x%x%x%x$") then c.accent = "#" .. low:gsub("#", "")
                    elseif low ~= "auto" and low ~= "" then problem("accent is auto or a color like #ffc0dc.") end
                elseif key == "font" then
                    if value ~= "" then c.font = value end
                elseif NUMBERS[key] then
                    local number, range = tonumber(value), NUMBERS[key]
                    if number and number >= range[1] and number <= range[2] then c[key] = number
                    else problem("%s needs a number from %g to %g.", key, range[1], range[2]) end
                elseif CHOICES[key] then
                    if value == "" then low = "no" end
                    if has(CHOICES[key], low) then c[key] = low
                    else problem("%s is %s.", key, table.concat(CHOICES[key], ", ")) end
                else
                    local groups, group = {}, {}
                    local list = LISTS[key]
                    for word in low:gsub("|", " | "):gmatch("[^%s,]+") do
                        word = ALIAS[word] or word
                        if word == "no" or word == "none" then -- the same as nothing
                        elseif list then
                            if has(list, word) then group[word] = true
                            else problem("%s has no “%s”.%s", key, word, hint(word, list)) end
                        elseif word == "|" then
                            if #group > 0 then groups[#groups + 1] = group end
                            group = {}
                        elseif has(config.WORDS, word) or word:match("^button%-[%w-]+$") then
                            group[#group + 1] = word
                        else
                            problem("there is no item called “%s”.%s", word, hint(word, config.WORDS))
                        end
                    end
                    if list then c[key] = group
                    else
                        if #group > 0 then groups[#groups + 1] = group end
                        c[key], written[key] = groups, true
                    end
                end
            end
        end
    end

    -- What is written wins over a default that has the same word.
    local mine, used = {}, {}
    for place in pairs(written) do
        for _, group in ipairs(c[place]) do for _, word in ipairs(group) do mine[word] = true end end
    end
    for _, place in ipairs(config.PLACES) do
        local groups = {}
        for _, group in ipairs(c[place]) do
            local kept = {}
            for _, word in ipairs(group) do
                if not written[place] and mine[word] then -- moved elsewhere
                elseif word:match("^button%-") and not c.buttons[word] then
                    errors[#errors + 1] = ("%s is in %s, but no line says what it does, like %s=camera | screenshot.")
                        :format(word, place, word)
                elseif used[word] then
                    errors[#errors + 1] = ("%s is in %s and again in %s. Only the first is shown.")
                        :format(word, used[word], place)
                else
                    used[word] = place
                    kept[#kept + 1] = word
                end
            end
            if #kept > 0 then groups[#groups + 1] = kept end
        end
        c[place] = groups
    end
    for name in pairs(c.buttons) do
        if not used[name] then
            errors[#errors + 1] = ("%s is ready but not on screen. Write %s in a place, like bottom-right."):format(name, name)
        end
    end
    return c, errors
end

return config
