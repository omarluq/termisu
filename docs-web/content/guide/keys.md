+++
title = "Keys"
description = "Key event helpers and key-matching predicates."
weight = 110
+++

# Keys

## Key Event Fields

```crystal
event.key
event.char
event.modifiers
```

## Modifier Checks

```crystal
event.ctrl?
event.alt?
event.shift?
event.meta?
```

Without enhanced keyboard mode, terminals send Alt+key as ESC followed by the
key's own byte. Termisu reports that as the same key with `Alt` added, including
control keys: `\e\x7f` is Backspace with Alt, `\e\x01` is `lower_a` with Ctrl
and Alt, and `\e\x00` is Space with Ctrl and Alt.

The control bytes `0x1C` to `0x1F` are reported as `backslash`, `right_bracket`,
`caret` and `underscore` with Ctrl (`Ctrl+\`, `Ctrl+]`, `Ctrl+^`, `Ctrl+_`).
Many terminals send the same bytes for Ctrl+4 to Ctrl+7 and Ctrl+/, so legacy
input cannot tell those apart.

## Common Helpers

```crystal
event.ctrl_c?
event.ctrl_d?
event.ctrl_q?
event.ctrl_z?
```

## Key Matching

```crystal
event.key.escape?
event.key.enter?
event.key.tab?
event.key.back_tab?
event.key.up?
event.key.down?
event.key.left?
event.key.right?
event.key.home?
event.key.end?
event.key.page_up?
event.key.page_down?
event.key.f1?
event.key.f12?
event.key.q?
event.key.lower_q?
event.key.upper_q?
```
