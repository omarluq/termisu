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

## Bracketed paste

Call `termisu.enable_bracketed_paste` and track `event.key.paste_start?` and
`event.key.paste_end?` on terminals that support it. Between those markers,
handle content **before** checking shortcuts. For example, a pasted `0x03`
can match `event.ctrl_c?`; it should not quit your application.

Termisu delivers key events, not a byte-for-byte copy. Decide which controls
to insert, normalize or discard rather than blindly appending `event.char`:

- NUL maps to Ctrl+Space. `0x01`–`0x1A` map to Ctrl+letters except for the
  special keys below. `0x1C`–`0x1F` retain the Ctrl+symbol mappings above.
- BS (`0x08`) and DEL (`0x7F`) both become Backspace. Tab remains Tab.
- CR and LF each produce Enter with `char` set to `\r` and `\n` respectively.
  You can collapse CRLF into one newline when inserting text.
- ESC produces Escape with `char` set to `\e`, not an Alt prefix or a cursor
  command. Only the exact `\e[201~` sequence ends the paste.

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
