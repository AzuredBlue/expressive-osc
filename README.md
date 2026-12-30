# expressive-osc

Material 3 Expressive controls for [mpv](https://mpv.io), in the accent color of your
desktop. 

## Install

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
