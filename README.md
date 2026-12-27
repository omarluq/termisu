# Termisu

[![Crystal Version](https://img.shields.io/badge/Crystal-%3E%3D1.17.0%2C%20%3C1.23.0-000000?style=flat&labelColor=171717&color=000000&logo=crystal&logoColor=white)](https://crystal-lang.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat&labelColor=171717&logo=opensourceinitiative&logoColor=white)](LICENSE)
[![Tests](https://img.shields.io/github/actions/workflow/status/omarluq/termisu/test.yml?style=flat&labelColor=171717&label=Tests&logo=github&logoColor=white)](https://github.com/omarluq/termisu/actions/workflows/test.yml)
[![Version](https://img.shields.io/github/release/omarluq/termisu?style=flat&labelColor=171717&color=28a745&label=Version&logo=semver&logoColor=white)](https://github.com/omarluq/termisu/releases)
[![codecov](https://img.shields.io/codecov/c/github/omarluq/termisu?style=flat&labelColor=171717&logo=codecov&logoColor=white&token=YW23EDL5T5)](https://codecov.io/gh/omarluq/termisu)
[![Docs](https://img.shields.io/badge/Docs-API%20Reference-5e5086?style=flat&labelColor=171717&logo=gitbook&logoColor=white)](https://crystaldoc.info/github/omarluq/termisu)
[![termisu.io](https://img.shields.io/badge/-termisu.io-5e5086?style=flat&labelColor=24292e&logo=safari&logoColor=white)](https://termisu.io)
[![Maintained](https://img.shields.io/badge/Maintained%3F-yes-28a745?style=flat&labelColor=171717&logo=checkmarx&logoColor=white)](https://github.com/omarluq/termisu)
![CodeRabbit Pull Request Reviews](https://img.shields.io/coderabbit/prs/github/omarluq/termisu?utm_source=oss&utm_medium=github&utm_campaign=omarluq%2Ftermisu&labelColor=171717&color=FF570A&link=https%3A%2F%2Fcoderabbit.ai&label=CodeRabbit+Reviews)
[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/omarluq/termisu)
[![Made with Love](https://img.shields.io/badge/Made%20with-Love-ff69b4?style=flat&labelColor=171717&logo=githubsponsors&logoColor=white)](https://github.com/omarluq/termisu)

<!--  [![All Contributors](https://img.shields.io/github/all-contributors/omarluq/termisu?style=flat&labelColor=171717&color=7f8c8d)](https://github.com/omarluq/termisu/graphs/contributors)-->

<img src="assets/termisu.png" align="right" alt="Termisu Logo" width="200"/>

Termisu _(/ˌtɛr.mɪˈsuː/ — like tiramisu, but for terminals)_ is a library that provides a sweet and minimalistic API for writing text-based user interfaces in pure Crystal. It offers an abstraction layer over terminal capabilities through cell-based rendering with double buffering, allowing efficient and flicker-free TUI development. The API is intentionally small and focused, making it easy to learn, test, and maintain. Inspired by termbox, Termisu brings similar simplicity and elegance to the Crystal ecosystem.

> [!IMPORTANT]
> While the API is fairly stable at this point this is still pre 1.0 software and is not battle tested, you might encounter some bugs, please help improve termisu by reporting them.

<a href="https://sonarcloud.io/project/overview?id=omarluq_termisu"><img src="https://sonarcloud.io/images/project_badges/sonarcloud-dark.svg" alt="SonarCloud Quality Gate"/></a>

## Installation

1. Add the dependency to your `shard.yml`:

```yaml
dependencies:
  termisu:
    github: omarluq/termisu
```

2. Run `shards install`

Supported Crystal versions are 1.17.x–1.22.x (Windows: 1.21.x–1.22.x).
Input readiness uses `Fiber::ExecutionContext::Isolated` when the runtime provides it,
with the existing internal `Thread` fallback on older or alternate runtimes.
Expanding this range requires validating worker creation, cancellation, and failure
propagation. Shutdown waits for the worker's code to finish before releasing its
resources; an isolated worker's underlying OS thread may remain in Crystal's pool.

## Usage

```crystal
require "termisu"

termisu = Termisu.new

begin
  # Set cells with colors and attributes
  termisu.set_cell(0, 0, 'H', fg: Termisu::Color.red, attr: Termisu::Attribute::Bold)
  termisu.set_cell(1, 0, 'i', fg: Termisu::Color.green)
  termisu.set_cursor(2, 0)
  termisu.render

  # Event loop with keyboard and mouse support
  termisu.enable_mouse
  loop do
    if event = termisu.poll_event(100)
      case event
      when Termisu::Event::Key
        break if event.key.escape?
        break if event.key.lower_q?
      when Termisu::Event::Mouse
        termisu.set_cell(event.x, event.y, '*', fg: Termisu::Color.cyan)
        termisu.render
      end
    end
  end
ensure
  termisu.close
end
```

See `examples/` for complete demonstrations:

- `showcase.cr` - Colors, attributes, and input handling
- `animation.cr` - Timer-based animation with async events

![Termisu Showcase](assets/demo-screenshot.png)

## API

### Initialization

```crystal
termisu = Termisu.new  # Enters raw mode + alternate screen
termisu.close          # Cleanup (always call in ensure block)
```

### Terminal

```crystal
termisu.size                  # => {width, height}
termisu.alternate_screen?     # => true/false
termisu.raw_mode?             # => true/false
termisu.current_mode          # => Mode flags or nil
```

### Cell Buffer

```crystal
termisu.set_cell(x, y, 'A', fg: Color.red, bg: Color.black, attr: Termisu::Attribute::Bold)
termisu.clear                 # Clear buffer
termisu.render                # Apply changes (diff-based)
termisu.sync                  # Force full redraw
```

Box drawing defaults to Unicode. On a terminal that supports DEC line graphics,
set `termisu.acs = true` before rendering ordinary cells such as
`termisu.set_cell(0, 0, '┌')`. This affects single-line `┌┐└┘─│├┤┬┴┼` only.
Missing or unsafe mappings fall back to Unicode; cells keep their original text
and width. Leave ACS off if your UTF-8 terminal ignores charset switches.

For OSC 8 hyperlinks, reuse a target across cells. An optional stable ID groups
fragments across partial redraws. Writing a cell without `link:` removes its link.

```crystal
link = Termisu::Hyperlink.new("https://example.org/docs", id: "docs")
"Docs".each_char_with_index { |ch, x| termisu.set_cell(x, 0, ch, link: link) }
termisu.render
```

Use trusted absolute ASCII URIs (up to 2048 bytes; percent-encode `;` and
non-ASCII text) and IDs of 1–128 ASCII letters, digits or `._~-`. Termisu does
not restrict URI schemes. Set `termisu.hyperlinks = false` for plain labels on
unsupported terminals. The buffer retains links separately from packed cell keys.

To keep a header and footer fixed, scroll the full rows between them (height ≥ 3):

```crystal
termisu.scroll_rows(top: 1, bottom: height - 2, lines: 1)
termisu.set_cell(0, height - 2, '>')
termisu.render
```

Bounds are zero-based and inclusive. Positive lines scroll up, negative down, and
zero leaves cells unchanged. Newly exposed rows are blank, including the entire
region when the distance reaches its height. Invalid bounds raise `ArgumentError`.
Scrolling includes staged edits and preserves the cursor. `render` uses terminal
scrolling when safe, otherwise it redraws changed cells.

### Image overlays (Crystal)

Run `bin/hace showcase` and press lowercase `g` to toggle a generated sunset
on the RGB gradient. It starts off. Try `TERMISU_SHOWCASE_IMAGE=text bin/hace showcase`
for ASCII, `TERMISU_SHOWCASE_IMAGE=kitty bin/hace showcase` for Kitty, or
`TERMISU_SHOWCASE_IMAGE=sixel:8x16 bin/hace showcase` **only** for a Sixel terminal
with 8×16 pixel cells (substitute measured width and height, each 1–99).
Invalid overrides use text. No terminal probes are sent.

```crystal
require "termisu"

image = Termisu::Graphics::Image.new(2, 1, Bytes[0, 0, 0, 255, 255, 255])
ui = Termisu.new
begin
  ui.place_image(0, image, x: 2, y: 1, columns: 2, rows: 1)
  ui.render
  sleep 2.seconds
  ui.delete_image(0)
  ui.render
ensure
  ui.close
end
```

| Protocol | Passive hints when `protocol:` is omitted | Requirements |
| --- | --- | --- |
| `:text` | Default, including TMUX, STY or ZELLIJ present | ASCII brightness samples, no upscaling |
| `:kitty` | `TERM=xterm-kitty` and positive `KITTY_WINDOW_ID` | Kitty graphics; reserve IDs `0x544d0001`–`0x544d0008` |
| `:sixel` | `TERM=wezterm` or `xterm-256color`, `TERM_PROGRAM=WezTerm`, nonnegative `WEZTERM_PANE` | Accurate `cell_pixels: {width, height}`, cursor-relative drawing and text overwrite erasure |

Explicit protocols bypass hints, which cannot guarantee support. Missing or unsafe
Sixel geometry falls back to ASCII; update it after font changes. Use packed RGB8
(top-down, no padding), 1–4096 per axis, at most 4,194,304 pixels. Slots 0–7 share
12 MiB. Place at nonnegative cell coordinates with 1–4096 columns and rows.
Overlays stay fixed to the viewport across text clears and scrolls. Dirty frames
repaint the viewport and retransmit images, so avoid high-frequency updates.

### Cursor

```crystal
termisu.set_cursor(x, y)
termisu.hide_cursor
termisu.show_cursor
```

### Events

```crystal
# Blocking
event = termisu.poll_event                # Block until event
event = termisu.wait_event                # Alias

# With timeout
event = termisu.poll_event(100)           # Timeout (ms), nil on timeout
event = termisu.poll_event(100.milliseconds)

# Non-blocking (select/else pattern)
event = termisu.try_poll_event            # Returns nil immediately if no event

# Iterator
termisu.each_event do |event|
  case event
  when Termisu::Event::Key        then # keyboard
  when Termisu::Event::Mouse      then # mouse click/move
  when Termisu::Event::Resize     then # terminal resized
  when Termisu::Event::Tick       then # timer tick (if enabled)
  when Termisu::Event::ModeChange then # mode switched
  end
end
```

### Event Types

`Event::Any` is the union type: `Event::Key | Event::Mouse | Event::Resize | Event::Tick | Event::ModeChange | Event::Preedit | Event::Focus`

```crystal
# Event::Key - Keyboard input
event.key                          # => Input::Key
event.char                         # => Char?
event.modifiers                    # => Input::Modifier
event.ctrl? / event.alt? / event.shift? / event.meta?

# Event::Mouse - Mouse input
event.x, event.y                   # Position (1-based)
event.button                       # => Mouse::Button
event.motion?                      # Mouse moved while button held
event.press?                       # Button press (not release/motion)
event.wheel?                       # Scroll wheel event
event.ctrl? / event.alt? / event.shift?

# Mouse::Button enum
event.button.left?
event.button.middle?
event.button.right?
event.button.release?
event.button.wheel_up?
event.button.wheel_down?

# Event::Resize - Terminal resized
event.width, event.height          # New dimensions
event.old_width, event.old_height  # Previous (nil if unknown)
event.changed?                     # Dimensions changed?

# Event::Tick - Timer tick (for animations)
event.frame                        # Frame counter (UInt64)
event.elapsed                      # Time since timer started
event.delta                        # Time since last tick
event.missed_ticks                 # Ticks missed due to slow processing (UInt64)

# Event::ModeChange - Terminal mode changed
event.mode                         # New mode (Terminal::Mode)
event.previous_mode                # Previous mode (Terminal::Mode?)
event.changed?                     # Did mode actually change?
event.to_raw?                      # Transitioning to raw mode?
event.from_raw?                    # Transitioning from raw mode?
event.to_user_interactive?         # Entering canonical/echo mode?
event.from_user_interactive?       # Leaving canonical/echo mode?
```

### Focus tracking (Crystal)

```crystal
termisu.enable_focus_tracking
termisu.each_event do |event|
  case event
  when Termisu::Event::Focus then redraw if event.focused? # false on focus loss
  when Termisu::Event::Key   then break if event.ctrl_c?
  end
end
termisu.disable_focus_tracking
```

Tracking is off by default and independent of mouse input. `focus_tracking?` reports
whether Termisu requested mode 1004, not whether the window is focused. Supported
terminals send focus changes; `suspend` temporarily disables reporting and `close`
resets it. `with_raw_input` receives the original bytes, including focus reports.

### Mouse & Keyboard

```crystal
termisu.enable_mouse               # Enable mouse tracking
termisu.disable_mouse
termisu.mouse_enabled?

termisu.enable_enhanced_keyboard   # Kitty protocol (Tab vs Ctrl+I)
termisu.disable_enhanced_keyboard
termisu.enhanced_keyboard?

termisu.enable_bracketed_paste     # Paste vs typing (mode 2004)
termisu.disable_bracketed_paste
termisu.bracketed_paste?
```

With bracketed paste on, a paste is delimited by `Key::PasteStart` and
`Key::PasteEnd`, and the terminal delivers the bytes between them verbatim
instead of translating line endings. Without it a pasted CRLF is byte-identical
to pressing Enter — and some terminals map the LF to a second CR, so one pasted
line break is indistinguishable from two deliberate Enters. Bracketing tells you
where the paste is; it does not normalize what is inside it, so a pasted CR is
still `Key::Enter` with `char == '\r'`.

Inside a paste the bytes are reported as they arrive rather than interpreted, so
a pasted escape sequence comes through as its own bytes (`Key::Escape`,
`Key::LeftBracket`, ...) instead of being read as a keystroke. That is what makes
the closing marker reliable: pasted content can no longer consume it, and
`Key::PasteEnd` always arrives — including when the marker is split across
reads.

```crystal
termisu.enable_bracketed_paste
pasting = false
termisu.each_event do |event|
  next unless event.is_a?(Termisu::Event::Key)
  case event.key
  when .paste_start? then pasting = true
  when .paste_end?   then pasting = false
  else                    handle(event, pasted: pasting)
  end
end
```

### Timer (for animations)

```crystal
# Sleep-based timer (portable, good for most use cases)
termisu.enable_timer(16.milliseconds)    # ~60 FPS tick events

# Kernel-level timer (Linux timerfd/epoll, macOS kqueue)
# More precise timing, better for high frame rates
termisu.enable_system_timer(16.milliseconds)

termisu.disable_timer                    # Disable either timer type
termisu.timer_enabled?
termisu.timer_interval = 8.milliseconds  # Change interval at runtime
```

#### Timer Comparison

| Feature               | Timer (sleep)                    | SystemTimer (kernel)                          |
| --------------------- | -------------------------------- | --------------------------------------------- |
| Mechanism             | `sleep` in fiber                 | timerfd/epoll (Linux), kqueue (macOS)         |
| Precision             | Good, scheduler-dependent jitter | Higher precision, kernel-driven               |
| Missed tick detection | Yes (channel backpressure drops) | Yes (kernel expirations + backpressure drops) |
| Portability           | All platforms                    | Linux, macOS, BSD                             |
| Best for              | Simple/portable animation loops  | High-refresh loops and tighter timing         |

#### Current Probe Results (No Render I/O)

Measured on this codebase with local probe scripts:

| Scenario                                | Mean Delta | Approx FPS | Missed Ticks |
| --------------------------------------- | ---------- | ---------- | ------------ |
| Timer (sleep) @144 idle                 | 7.003ms    | 142.8      | 0            |
| SystemTimer @144 idle                   | 6.944ms    | 144.0      | 0            |
| Timer (sleep) @144 +4ms work            | 7.005ms    | 142.7      | 0            |
| SystemTimer @144 +4ms work              | 6.945ms    | 144.0      | 0            |
| SystemTimer @144 + input source enabled | 6.944ms    | 144.0      | 0            |

**Notes:**

- These numbers isolate event-loop/timer behavior and do not include terminal render/flush costs.
- End-to-end FPS with heavy drawing still depends on terminal emulator, output volume, and app workload.
- `event.missed_ticks` is useful for detecting timer pressure and compensating animation/game state updates.

### Terminal Modes

Temporarily switch terminal modes for shell-out, password input, or custom I/O.
Mode changes emit `Event::ModeChange` events and automatically coordinate with the event loop.

```crystal
# Shell-out: Exit TUI, run shell commands, return seamlessly
termisu.with_cooked_mode(preserve_screen: false) do
  puts "You're in the normal terminal!"
  system("vim file.txt")
end
# TUI automatically restored with full redraw

# Suspend alias (same as with_cooked_mode, preserve_screen: false)
termisu.suspend do
  system("git commit")
end

# Password input: Hidden typing (no echo)
termisu.with_password_mode do
  print "Password: "
  password = gets.try(&.chomp)
end

# Cbreak mode: Character-by-character with echo (Ctrl+C works)
# Windows: raises NotImplementedError (noncanonical echo is unsupported).
termisu.with_cbreak_mode do
  print "Press any key: "
  char = STDIN.read_char
end

# Custom mode with specific flags
custom = Termisu::Terminal::Mode::Echo | Termisu::Terminal::Mode::Signals
termisu.with_mode(custom, preserve_screen: true) do
  # Your custom mode code
end

# Check current mode
termisu.current_mode  # => Mode flags or nil (raw mode)
```

#### Mode Flags

Individual flags map to POSIX termios settings:

```crystal
Termisu::Terminal::Mode::None             # Raw mode (no processing)
Termisu::Terminal::Mode::Canonical        # Line-buffered input (ICANON)
Termisu::Terminal::Mode::Echo             # Echo typed characters (ECHO)
Termisu::Terminal::Mode::Signals          # Ctrl+C/Z signals (ISIG)
Termisu::Terminal::Mode::Extended         # Extended input processing (IEXTEN)
Termisu::Terminal::Mode::FlowControl      # XON/XOFF flow control (IXON)
Termisu::Terminal::Mode::OutputProcessing # Output processing (OPOST)
Termisu::Terminal::Mode::CrToNl           # CR to NL translation (ICRNL)

# Combine flags with |
custom = Mode::Echo | Mode::Signals
```

#### Mode Presets

```crystal
Mode.raw         # Full TUI control
Mode.cbreak      # Char-by-char with feedback
Mode.cooked      # Shell-out, external programs
Mode.full_cooked # Complete shell emulation
Mode.password    # Secure input (no echo)
Mode.semi_raw    # TUI with Ctrl+C support
```

| Preset      | Canonical | Echo | Signals | Use Case                     |
| ----------- | --------- | ---- | ------- | ---------------------------- |
| raw         | -         | -    | -       | Full TUI control             |
| cbreak      | -         | ✓    | ✓       | Char-by-char with feedback   |
| cooked      | ✓         | ✓    | ✓       | Shell-out, external programs |
| full_cooked | ✓         | ✓    | ✓       | Complete shell emulation     |
| password    | ✓         | -    | ✓       | Secure text entry            |
| semi_raw    | -         | -    | ✓       | TUI with Ctrl+C support      |

On Windows, applying `Mode.cbreak` (including via `with_cbreak_mode`) raises `NotImplementedError`
because console echo requires canonical input. `FlowControl`, `CrToNl`, and
`OutputProcessing` are POSIX-only flags and are ignored by Windows consoles,
including in `full_cooked`; `current_mode` retains the requested flags.

#### Convenience Methods

```crystal
termisu.with_cooked_mode { }      # Shell-out mode
termisu.with_cbreak_mode { }      # Char-by-char with echo
termisu.with_password_mode { }    # Hidden input
termisu.suspend { }               # Alias for with_cooked_mode(preserve_screen: false)
termisu.with_mode(mode) { }       # Custom mode
```

#### Options

- `preserve_screen: true` - Stay in alternate screen (overlay mode)
- `preserve_screen: false` - Exit alternate screen (shell-out mode)

#### Fiber ownership

Mode scopes may be nested in the same fiber. Across fibers, Termisu serializes the
entire scope: snapshot, transition, user block, and restoration all finish before
the next fiber enters. `close` called from another fiber waits for an active scope
to restore, then rejects scopes that were queued when closing began. Calling
`close` from the fiber that owns a mode scope is rejected before teardown; close
the instance after the block returns instead.

Because ownership is held while your block runs, do not wait inside a mode block
for another fiber to enter a mode scope or close the same `Termisu` or `Terminal`.
Those are prohibited wait cycles: the other fiber cannot proceed until the first
block returns. Coordinate unrelated work outside the mode scope instead.

The facade mode gate is held while its input-pause depth is updated and while the
terminal mode gate runs. The input lock is never held while waiting for the
terminal gate or running user code. Close uses each mode gate only as a barrier
and releases it before stopping or joining event sources. Applications should
use the scoped APIs rather than coordinating these ownership domains themselves.

### Colors

```crystal
Color.red, Color.green, Color.blue       # ANSI-8
Color.bright_red, Color.bright_green     # Bright variants
Color.ansi256(208)                       # 256-color palette
Color.rgb(255, 128, 64)                  # TrueColor
Color.from_hex("#FF8040")                # Hex string
Color.grayscale(12)                      # Grayscale (0-23)

color.to_rgb                             # Convert to RGB
color.to_ansi256                         # Convert to 256
color.to_ansi8                           # Convert to 8
```

By default, Termisu sends colors as requested. Set `termisu.color_depth = :auto`
to sample `TERM` and `COLORTERM` at assignment, or force `:ansi8`, `:ansi256`,
or `:rgb`. Read `termisu.color_depth` for the resolved ceiling. Changing it
repaints on the next render without changing stored cells or default colors.

Detection uses direct-color TERM suffixes or `COLORTERM=truecolor`/`24bit`,
then `256color`, otherwise ANSI-8. `screen`/`tmux` TERM names ignore inherited
COLORTERM; `linux` and `dumb` use ANSI-8. No terminal queries are sent.

### Attributes

```crystal
Termisu::Attribute::None
Termisu::Attribute::Bold
Termisu::Attribute::Dim
Termisu::Attribute::Cursive      # Italic
Termisu::Attribute::Italic       # Alias for Cursive
Termisu::Attribute::Underline
Termisu::Attribute::Blink
Termisu::Attribute::Reverse
Termisu::Attribute::Hidden
Termisu::Attribute::Strikethrough

# Combine with |
attr = Termisu::Attribute::Bold | Termisu::Attribute::Underline
strike = Termisu::Attribute::Strikethrough | Termisu::Attribute::Dim
```

On terminals supporting [extended underlines](https://sw.kovidgoyal.net/kitty/underlines/),
opt in to `:single`, `:double`, `:curly`, `:dotted` or `:dashed` and independent color:

```crystal
termisu.extended_underlines = true
termisu.set_cell(0, 0, '!', underline_style: Termisu::UnderlineStyle::Curly, underline_color: Termisu::Color.red)
```

A non-default color alone implies single underline and follows `color_depth`.
Omit the color to follow the foreground. With the option off (default), nonstandard
attribute capabilities or a legacy renderer, decorated cells use plain underline.
The Crystal options do not change ABI 2 or the Bun bindings.

### Keys

```crystal
# Key event properties
case event
when Termisu::Event::Key
  event.key                      # => Input::Key enum
  event.char                     # => Char? (printable character)
  event.modifiers                # => Input::Modifier flags
end

# Modifier checks (on Event::Key)
event.ctrl?                      # Ctrl held
event.alt?                       # Alt/Option held
event.shift?                     # Shift held
event.meta?                      # Meta/Super/Windows held

# Common shortcuts
event.ctrl_c?
event.ctrl_d?
event.ctrl_q?
event.ctrl_z?

# Check for any modifier
event.modifiers == Termisu::Input::Modifier::None # No modifiers held
event.modifiers.ctrl?            # Direct modifier check
event.modifiers & Input::Modifier::Ctrl  # Bitwise check

# Key matching - Special keys
event.key.escape?
event.key.enter?
event.key.tab?
event.key.back_tab?              # Shift+Tab
event.key.backspace?
event.key.space?
event.key.delete?
event.key.insert?

# Key matching - Arrow keys
event.key.up?
event.key.down?
event.key.left?
event.key.right?

# Key matching - Navigation
event.key.home?
event.key.end?
event.key.page_up?
event.key.page_down?

# Key matching - Function keys (F1-F24)
event.key.f1?
event.key.f12?

# Key matching - Letters
event.key.q?                     # Case-insensitive (a? - z?)
event.key.lower_q?               # Case-sensitive lowercase
event.key.upper_q?               # Case-sensitive uppercase

# Key matching - Numbers
event.key.num_0?                 # num_0? - num_9?

# Key predicates
event.key.letter?                # A-Z or a-z
event.key.digit?                 # 0-9
event.key.function_key?          # F1-F24
event.key.navigation?            # Arrows + Home/End/PageUp/PageDown
event.key.printable?             # Has character representation
event.key.to_char                # => Char? for printable keys
```

### Modifiers

Compare modifiers directly with `Input::Modifier::None` to check whether none are set.
The flags-generated `none?` predicate checks inclusion of the zero-valued `None` member,
so it is not an emptiness check.

```crystal
Input::Modifier::None
Input::Modifier::Shift
Input::Modifier::Alt             # Alt/Option
Input::Modifier::Ctrl
Input::Modifier::Meta            # Super/Windows

# Combine with |
mods = Input::Modifier::Ctrl | Input::Modifier::Shift

# Check modifiers
mods.ctrl?
mods.shift?
mods.alt?
mods.meta?
```

## Roadmap

**Current Status**

| Component            | Status      |
| -------------------- | ----------- |
| Terminal I/O         | ✅ Complete |
| Terminfo             | ✅ Complete |
| Double Buffering     | ✅ Complete |
| Colors               | ✅ Complete |
| Termisu::Attributes  | ✅ Complete |
| Keyboard Input       | ✅ Complete |
| Mouse Input          | ✅ Complete |
| Event System         | ✅ Complete |
| Async Event Loop     | ✅ Complete |
| Resize Events        | ✅ Complete |
| Timer/Tick Events    | ✅ Complete |
| Terminal Modes       | ✅ Complete |
| Synchronized Updates | ✅ Complete |
| Unicode/Wide Chars   | ✅ Complete |
| C ABI                | ✅ Complete |
| JS bindings          | wip         |
| Image protocols      | planned     |

## Interop

### C ABI (Experimental)

Termisu exports a C ABI for non-Crystal callers (C/C++/Rust/Zig via FFI).

**ABI 2 migration:** Rebuild the native library and callers together. ABI 1 shipped
both 96-byte and 128-byte event layouts. ABI 2 requires a 128-byte `termisu_event_t`.
Check `termisu_abi_version() == TERMISU_FFI_VERSION` before creating a handle.
The new C header maps `termisu_poll_event` to `termisu_poll_event_v2`; direct FFI
bindings must load that symbol explicitly. The old symbol returns
`TERMISU_STATUS_INVALID_ARGUMENT` without reading input or writing an event.

Build the shared library:

```bash
bin/hace ffi:build
```

This generates `bin/libtermisu.so` on Linux and `bin/libtermisu.dylib` on macOS.

Header file:

```text
include/termisu/ffi.h
```

Build and run the C example:

```bash
bin/hace ffi:example:build
bin/hace ffi:example:run
```

Minimal C usage:

```c
#include "termisu/ffi.h"

int main(void) {
  if (termisu_abi_version() != TERMISU_FFI_VERSION) {
    return 1;
  }

  termisu_handle_t h = termisu_create(1); /* sync updates on */
  if (h == 0) {
    return 1;
  }

  int32_t status = termisu_set_cell(h, 0, 0, 'H', NULL);
  if (status == TERMISU_STATUS_OK) {
    status = termisu_render(h);
  }
  int32_t cleanup = termisu_destroy(h);
  return status != TERMISU_STATUS_OK || cleanup != TERMISU_STATUS_OK;
}
```

### JavaScript Package (@termisu/core)

`@termisu/core` is a Bun + TypeScript wrapper over the Termisu C ABI using `bun:ffi`.

Package location:

```text
javascript/core/
```

Install dependencies from repo root:

```bash
bun install
```

Build and typecheck from repo root:

```bash
bin/hace js:typecheck
bin/hace js:build
```

Runtime requirement:

- Built native library (`bin/libtermisu.so` on Linux, `bin/libtermisu.dylib` on macOS) via `bin/hace ffi:build`
- Or set `TERMISU_LIB_PATH` to your full native library path

## Inspiration

Termisu is inspired by and follows some of the design philosophy of:

- [nsf/termbox](https://github.com/nsf/termbox) - The original termbox library
- [nsf/termbox-go](https://github.com/nsf/termbox-go) - Go implementation of termbox

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for detailed guidelines.

1. Fork it (<https://github.com/omarluq/termisu/fork>)
2. Create your feature branch (`git checkout -b my-new-feature`)
3. Commit your changes (`git commit -am 'Add some feature'`)
4. Push to the branch (`git push origin my-new-feature`)
5. Create a new Pull Request

## Contributors

[![Termisu contributors and what they contributed](CONTRIBUTOR_MURAL.svg)](https://github.com/omarluq/termisu/graphs/contributors)

## License

The shard is available as open source under the terms of the [MIT License](LICENSE.txt).

## Code of conduct

Everyone interacting in this project’s codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](CODE_OF_CONDUCT.md).
