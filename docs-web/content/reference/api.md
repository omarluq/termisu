+++
title = "API Cheatsheet"
description = "High-signal Termisu API snippets for daily use."
weight = 20
aliases = ["/reference/config/"]
+++

# API Cheatsheet

## Lifecycle

```crystal
termisu = Termisu.new
begin
  # app loop
ensure
  termisu.close
end
```

## Render + Cursor

```crystal
termisu.set_cell(x, y, 'X', fg: Termisu::Color.cyan)
termisu.set_cursor(x + 1, y)
termisu.render
termisu.sync
```

Both `set_cell` overloads accept `link: Termisu::Hyperlink?` (default `nil`).
Reuse `Termisu::Hyperlink.new(uri, id: "docs")` across cells; the optional
stable ID groups fragments. Supply a trusted absolute ASCII URI (≤2048 bytes,
percent-encode `;` and non-ASCII text) and an ID of 1–128 ASCII letters, digits
or `._~-`. `termisu.hyperlinks?` defaults to `true`; `termisu.hyperlinks = false`
suppresses OSC 8 output without removing stored links. Re-enable output and
call `termisu.render` to display them again.

## Image overlays (Crystal)

Run `bin/hace showcase` and press `g` to show or hide the sunset in the RGB
section. Set `TERMISU_SHOWCASE_IMAGE` to `text`, `kitty` or `sixel:8x16`
(replace 8 and 16 with actual cell pixel dimensions, 1–99 each). Invalid
values select text. With no override, the showcase supplies no pixel geometry.

```crystal
image = Termisu::Graphics::Image.new(2, 1, Bytes[0, 0, 0, 255, 255, 255])
termisu.place_image(0, image, x: 0, y: 0, columns: 2, rows: 1, protocol: :text)
termisu.render
sleep 1.second
termisu.delete_image(0)
termisu.render
```

`Termisu::Graphics::Protocol.resolve` reads hints without probing. Explicit
`protocol:` bypasses detection, including the text default under tmux, screen
and Zellij. Hints do not verify emulator capabilities.

| Protocol | Passive selection | Notes |
| --- | --- | --- |
| `:text` | Otherwise | ASCII luminance, sampled without enlargement |
| `:kitty` | `xterm-kitty` and positive `KITTY_WINDOW_ID` | Reserve Kitty IDs `0x544d0001`–`0x544d0008` |
| `:sixel` | `wezterm` or `xterm-256color` with `TERM_PROGRAM=WezTerm` and nonnegative `WEZTERM_PANE` | Supply `cell_pixels: {width, height}` and refresh after font changes |

Sixel needs cursor-relative drawing and text overwrite erasure. Missing geometry,
size mismatches, bottom-margin risk or unsafe rasters (including a scratch estimate
above 16 MiB) select text. Image and scaled Sixel dimensions are limited to 4096
per axis and 4,194,304 pixels. Supply exactly three bytes per pixel in RGB order,
rows top to bottom without padding. Slots 0–7 share 12 MiB of RGB.

Place or replace a slot at nonnegative zero-based coordinates with 1–4096 columns
and rows. Higher slots paint last; avoid mixing protocols over the same cells.
Overlays clip to the viewport and do not move or disappear on text scroll or clear.
Delete explicitly and render to reveal current cells. Dirty frames repaint the full
viewport and resend images. The C/Bun ABI and custom renderer interface are unchanged.

## Input

```crystal
event = termisu.poll_event(100)
if event.is_a?(Termisu::Event::Key)
  exit if event.key.escape?
end
```

## Modes

```crystal
termisu.with_cooked_mode { system("git status") }
termisu.with_password_mode { password = gets }
```

## Timers

```crystal
termisu.enable_system_timer(16.milliseconds)
termisu.disable_timer
```

## More

- API docs: <https://crystaldoc.info/github/omarluq/termisu>
- Source examples: `examples/showcase.cr`, `examples/animation.cr`
