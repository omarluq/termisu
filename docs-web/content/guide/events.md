+++
title = "Events"
description = "Event polling and event-loop patterns."
weight = 40
+++

# Events

The event loop delivers `Event::Any` values.

## Polling APIs

```crystal
# Blocking
event = termisu.poll_event
event = termisu.wait_event

# Timeout
event = termisu.poll_event(100)
event = termisu.poll_event(100.milliseconds)

# Non-blocking
event = termisu.try_poll_event
```

## Slow consumers

The event loop shares one FIFO channel across sources (32 slots by default).
Events arrive in enqueue order, not necessarily in the order different sources
observed them. When the channel fills:

- **Input** parses one event, then waits for space to deliver it before
  parsing another. If stopping cancels the send, Input keeps the event and
  retries it first on restart. While that event is pending, `with_raw_input`
  raises `Termisu::InputOwnershipError`. Events already in the channel stay there.
- **Resize** waits for space, but stopping cancels the pending send. Resize
  signals coalesce, and polling samples the current size, so intermediate sizes
  may never be observed.
- **Timer and SystemTimer** drop ticks rather than wait. The next delivered
  tick in that run counts the drops in `missed_ticks`. `SystemTimer` also
  counts extra expirations reported by the kernel.
- **ModeChange** notifications are dropped without retry. The mode change
  itself still takes effect.

Custom sources choose their own delivery policy.

## Iterator Pattern

```crystal
termisu.each_event do |event|
  case event
  when Termisu::Event::Key
  when Termisu::Event::Mouse
  when Termisu::Event::Resize
  when Termisu::Event::Tick
  when Termisu::Event::ModeChange
  when Termisu::Event::Preedit
  end
end
```
