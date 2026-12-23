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
