# expressive-osc

Material 3 Expressive controls for [mpv](https://mpv.io), in the accent color of your
desktop. 

![The controls in use: play button, timeline with previews, dragging, the subtitle, audio and episode menus, and seeking with keys](https://raw.githubusercontent.com/AzuredBlue/expressive-osc/media/demo.webp)

## Install

1. Put this folder into `scripts/` of the mpv config folder.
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

## From another Lua script

Check `local t = mp.get_property_native("user-data/expressive-osc/ui")` when showing UI.
If `t` exists and `t.version == 1`, load `local ui = assert(loadfile(t.dir .. "/ui.lua"))(t)`
once and reuse it. `ui.message("Playing", "2/5", 2)` replaces the previous message in place.

For a panel, pass `ui.panel(function(put, theme, w, h, dt, progress, opacity, put_above) ... end)`. What changes often can go to `put_above`: when the function returns `true`, only that is sent and the rest stays as it was.
Use `theme.colors`, `theme.scale`, `put(ui.draw.text(...))` and the helpers in `widgets.lua`.
Handle input in your script. Match your mouse sections with `ui.capture(false, { { x0=10, y0=60, x1=320, y1=400 } })`
in screen pixels. Call `ui.capture(true)` on press and `ui.capture(false)` on release.
Leave keys to an open `ui.menu`. Call `ui.redraw()` on changes and `ui.close()` to dismiss.
Springs and theme changes redraw automatically.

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

## License

[MIT](LICENSE)
