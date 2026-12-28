+++
title = "Mouse and Keyboard"
description = "Input feature toggles for mouse tracking and enhanced keyboard mode."
weight = 60
+++

# Mouse and Keyboard

## Mouse

```crystal
termisu.enable_mouse
termisu.disable_mouse
termisu.mouse_enabled?
```

## Enhanced Keyboard

```crystal
termisu.enable_enhanced_keyboard
termisu.disable_enhanced_keyboard
termisu.enhanced_keyboard?
```

Enhanced keyboard mode helps disambiguate key combos (for example `Tab` vs `Ctrl+I`).
Keypad keys are reported as their main-keyboard equivalents, so keypad Enter is
still `Enter`.

## Reading raw input

`with_raw_input` pauses the event parser and gives the calling fiber exclusive
access to the reader. It does not change terminal modes. Bytes you consume
here will not become events.

```crystal
byte = termisu.with_raw_input do
  termisu.read_byte if termisu.wait_for_input(1000)
end
```

Only the owning fiber can call `read_byte`, `read_bytes`, `peek_byte`,
`input_available?`, or `wait_for_input`. It can nest leases. Leaving the
outermost block releases the reader even if the block raises. Parsing resumes
once any overlapping mode pause also ends, unless Termisu has closed.

Raw calls without a lease, competing leases from another fiber, and leases
after close raise `Termisu::InputOwnershipError`. A lease can also fail with
that error if the parser retains part of a sequence or an undelivered event.
Let the parser finish and drain pending events before retrying.
