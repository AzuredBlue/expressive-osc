# expressive-osc

Material 3 Expressive controls for [mpv](https://mpv.io), in the accent color of your
desktop. 

![The controls in use: play button, timeline with previews, dragging, the subtitle, audio and episode menus, and seeking with keys](https://raw.githubusercontent.com/AzuredBlue/expressive-osc/media/demo.webp)

## Install

Needs mpv 0.38 or newer.

1. Put this folder into `scripts/` of the mpv config folder, `~/.config/mpv` or on Windows `%APPDATA%\mpv`:

       git clone --single-branch https://github.com/AzuredBlue/expressive-osc ~/.config/mpv/scripts/expressive-osc

   It must be called `expressive-osc`, because mpv names the script after it. The ZIP from GitHub unpacks
   as `expressive-osc-main`: rename it, or the commands below do nothing.
2. Copy `expressive-osc.conf` to `script-opts/`.
3. Add this to `mpv.conf`. It hides mpv's own controls and the window's title bar:

       osc=no
       border=no

If the controls look choppy while a video plays, also add `video-sync=display-resample`. mpv
normally redraws them only when the video shows a new picture, about 24 times per second. With
this setting they move as smoothly as your screen allows.

[thumbfast](https://github.com/po5/thumbfast) adds pictures to the timeline. Without it, the
timeline shows the time and the chapter.
[mpv-oped](https://github.com/AzuredBlue/mpv-oped) finds openings and endings that the file
does not mark, and its skip button is drawn by these controls.

## Settings

`expressive-osc.conf` explains every line. For example, to move the clock to the top
and add a screenshot button:

    top-center=elapsed
    bottom-left=button-shot
    button-shot=camera | screenshot

Mistakes are shown in the player with their line number.

To open a menu with a key, in `input.conf`:

    m script-message-to expressive_osc menu
    e script-message-to expressive_osc menu playlist

`playlist`, `chapter`, `subtitles`, `audio`, `video` and `quality` work as well.

## From another script

Two commands are enough to look like a part of these controls. Without them, or with other
controls, `mp.commandv` returns nothing, so the script can show its own.

A message in the top left corner, with an optional detail and time in seconds. Long ones get up to three lines:

```lua
if not mp.commandv("script-message-to", "expressive_osc", "message", "Saved", "2/5", 2) then
    mp.osd_message("Saved 2/5")
end
```

A menu with search, keyboard and mouse. `value` is the command to run, as text or as a list:

```lua
mp.commandv("script-message-to", "expressive_osc", "open-menu", utils.format_json({
    title = "speeds",
    items = {
        { title = "Normal", hint = "1x", value = "set speed 1", active = true },
        { title = "Fast", hint = "1.5x", value = { "script-message-to", mp.get_script_name(), "picked", "1.5" } },
    },
}))
```

`update-menu` takes the same and replaces the rows while that menu is open. What was typed stays, and the selection
follows the active row unless the user has moved it.

### Your own panel

For anything else, draw with the same shapes, colors and springs:

```lua
local theme = mp.get_property_native("user-data/expressive-osc/ui")
if not theme or theme.version ~= 1 then return end -- other controls: draw your own
local ui = loadfile(theme.dir .. "/ui.lua")(theme)

ui.panel(function(put, theme, w, h, dt, progress, opacity)
    local S, C = theme.scale, theme.colors
    local x, y = theme.left * S, theme.top * S
    ui.capture(false, { { x0 = x, y0 = y, x1 = x + 240 * S, y1 = y + 60 * S } }) -- keeps the controls off this area
    local a, clip = ui.grow(put, C, S, x, y, 240 * S, 60 * S, progress)
    put(clip .. (ui.draw.text("Hello", x + 18 * S, y + 30 * S, 14 * S, C.ink, a, { an = 4 }) or ""))
end)
```

- `ui.redraw()` draws again after a change, `ui.close()` closes. Springs and a new theme redraw by themselves.
- `widgets.lua` has plates, rows, sliders and springs, `draw.lua` text, shapes and icons.
- Keys and clicks are yours. Call `ui.capture(true)` on press and `ui.capture(false)` on release, and
  leave the keys alone while `ui.menu` is true.
- What changes often can go to an eighth argument, `put_above`. If the function returns `true`, only that
  is sent and the rest stays as it was. It replaces all that was in it before.
- Pictures (`overlay-add`) lie above everything and cannot fade. `ui.draw.round(data, w, h, radius)` rounds the corners
  of raw bgra pixels and returns them with their new width. Show them while `progress == 1`, `theme.top == theme.rest`
  and not `ui.menu`, and take them away before `ui.close()` and in `ui.cleared`, a function of yours that runs at the end.

## Files

| File | What it does |
| --- | --- |
| `main.lua` | layout, animation, input |
| `items.lua` | what each word of the config shows and does, and the menus |
| `config.lua` | reads the config |
| `draw.lua` | shapes, icons, text |
| `widgets.lua` | springs, plates, menu rows and sliders |
| `ui.lua` | messages and panels for other scripts |
| `color.lua` | the shades of the accent |
| `accent.lua` | the accent and font of the desktop |
| `tests/` | runs all of it without a player: `luajit tests/run.lua` |

## License

[MIT](LICENSE)
