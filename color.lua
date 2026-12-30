-- Every shade comes from one accent color, in OKLCH like the desktop theme.

local color = {}

local function to_linear(v) return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
local function to_srgb(v)
    v = math.max(0, math.min(1, v))
    return v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055
end
local function cube_root(v) return v < 0 and -((-v) ^ (1 / 3)) or v ^ (1 / 3) end

local function lch(rgb)
    local r, g, b = to_linear(rgb[1]), to_linear(rgb[2]), to_linear(rgb[3])
    local l = cube_root(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    local m = cube_root(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    local s = cube_root(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    local a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    local c = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, math.sqrt(a * a + c * c), math.atan2(c, a)
end

local function rgb(L, C, h)
    local a, b = C * math.cos(h), C * math.sin(h)
    local l = (L + 0.3963377774 * a + 0.2158037573 * b) ^ 3
    local m = (L - 0.1055613458 * a - 0.0638541728 * b) ^ 3
    local s = (L - 0.0894841775 * a - 1.2914855480 * b) ^ 3
    return {
        to_srgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
        to_srgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
        to_srgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
    }
end

function color.mix(a, b, share)
    return { a[1] + (b[1] - a[1]) * share, a[2] + (b[2] - a[2]) * share, a[3] + (b[3] - a[3]) * share }
end

-- &HBBGGRR&, as subtitles want it
function color.ass(c)
    return ("&H%02X%02X%02X&"):format(
        math.floor(c[3] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[1] * 255 + 0.5))
end

function color.hex(text)
    local r, g, b = text:match("^#?(%x%x)(%x%x)(%x%x)$")
    return r and { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }
end

function color.palette(accent)
    local l, c, h = lch(accent)
    local mix, p = color.mix, {}
    p.surface = rgb(0.165, math.min(c * 0.42, 0.034), h)
    p.primary = rgb(math.max(l, 0.8), math.min(c, 0.15), h)
    p.on_primary = rgb(0.33, math.min(c, 0.09), h)
    p.ink = rgb(0.93, math.min(c * 0.45, 0.035), h)
    p.dim = rgb(0.77, math.min(c * 0.8, 0.06), h)
    p.box = mix(p.surface, p.primary, 0.09)
    p.tone = mix(p.surface, p.primary, 0.28)
    p.hover = mix(p.surface, p.primary, 0.44)
    p.press = mix(p.surface, p.primary, 0.50)
    p.track = mix(p.box, p.primary, 0.30)
    p.track_hot = mix(p.box, p.primary, 0.60)
    p.play_hot = mix(p.surface, p.primary, 0.78)
    p.danger = color.hex("#ffb4ab")
    p.black = { 0, 0, 0 }
    return p
end

return color
