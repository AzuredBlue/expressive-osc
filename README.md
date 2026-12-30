# expressive-osc

Material 3 Expressive controls for [mpv](https://mpv.io), in the accent color of your
desktop. Connected button groups, springs, and nothing on screen until the pointer is near.

- **One accent.** Every shade comes from the color of KDE Plasma or Windows, or from one you set.
- **No play button.** Bind pausing to any click you like; a short pulse shows that it worked.
- **Chapters are parts of the timeline**, openings and endings in a lighter tone, with a
  button to skip them.
- **Menus** for episodes, subtitles, audio and quality. Type to search.
- **Volume bar and seek hint** that show briefly when you use the keys or the wheel.
- **One line per place** in the config, and it applies when you save.

## Install

Tested with mpv 0.42 on Linux. The Windows part (accent and font) is written but not tested yet.

1. Put this folder into `scripts/` of the mpv config folder.
2. Copy `expressive-osc.conf` to `script-opts/`.
3. Set this in `mpv.conf`, and remove other controls such as uosc from `scripts/`:

       osc=no
       border=no
       video-sync=display-resample

4. To pause with the right button, put `MBTN_RIGHT cycle pause` into `input.conf`.

[thumbfast](https://github.com/po5/thumbfast) adds pictures to the timeline.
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

## Files

| File | What it does |
| --- | --- |
| `main.lua` | layout, animation, input |
| `items.lua` | what each word of the config shows and does, and the menus |
| `config.lua` | reads the config |
| `draw.lua` | shapes, icons, text |
| `color.lua` | the shades of the accent |
| `accent.lua` | the accent and font of the desktop |
