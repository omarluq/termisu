+++
title = "Cell Buffer"
description = "Back/front buffer behavior and rendering calls."
weight = 20
+++

# Cell Buffer

Termisu renders through a double-buffered grid:

- Back buffer receives writes via `set_cell`.
- Front buffer stores the last rendered frame.
- `render` emits only diffs.

## Core Calls

```crystal
termisu.set_cell(x, y, 'A', fg: Color.red, bg: Color.black, attr: Termisu::Attribute::Bold)
termisu.clear
termisu.render
termisu.sync
```

Use `sync` for full redraws (for example after large external changes), and `render` for normal frame updates.

Reuse an OSC 8 target across a label. A stable optional ID helps the terminal
group the label even when only part of it is redrawn.

```crystal
link = Termisu::Hyperlink.new("https://example.org/docs", id: "docs")
"Docs".each_char_with_index { |ch, x| termisu.set_cell(x, 0, ch, link: link) }
termisu.render
```

Use trusted absolute ASCII URIs (maximum 2048 bytes; percent-encode `;` and
non-ASCII text). IDs allow 1–128 ASCII letters, digits or `._~-`. Omit `link:`
when overwriting a cell to remove the link. Set `termisu.hyperlinks = false`
to render plain text without changing stored links.
