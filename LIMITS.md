# Limits

As many tasks can wait as a runtime can hold, 65536 (`Async.MaxCapacity`). `Async.Spawn` and `Async.Start` say `Full` first. A poller takes 8.4 MB of
address space. Declared at module level, it only uses memory for the most places that were in use at one time, 80 bytes each, and up to 3.1 MB for time
limits. Declared in a procedure, all of it is taken from the heap at every call.

The system has a limit of its own: a program may often open only 1024 files on Linux, 256 on macOS. `ulimit -n` shows and changes it. macOS allows no
program more than about 10000.

**Very many sockets ready at one moment.** `Next` first takes all sockets that are ready, then gives the next step. With 10000 of them, one call took 50
to 110 ms on a busy Linux machine, with 1000 it took 3 to 20 ms. The steps after it come without that delay. A sleeping task can go on later by that
much. The reason: a task that waits again puts its socket behind all others. If `Next` took only a few, such a socket could stay behind for ever, and
its task would hear `TimedOut` although data is there.

**Windows** was not tested. The makers of the compiler name about 173 µs there to begin or end one wait when 4000 sockets are watched. We have not
measured that.

## most-milliseconds
- Value: 2147483647 milliseconds (24 days)
- Why: the system takes no more. A larger number is a mistake anyway, such as a time in the place of a number of milliseconds.
- At the limit: `Next` and `Sleep` say `Async.Invalid`. `Forever` has no end.

## taking-turns
- Value: 16, 8, 128
- Why: after 16 tasks `Next` looks at the sockets again, so that tasks which are always ready do not hold them up. The system does not say that a
  stream was closed in the same program, so `Next` also checks 8 sockets each time, and up to 128 when no task can go on. More of either would cost
  processor time.
- At the limit: nothing is refused. With more than 128 sockets, a task can get `Gone` up to 10 ms late, and 10 µs more for each socket: 110 ms with
  10000. You lose nothing if you close a stream only when no task waits for it.

## reader-and-writer
- Value: 2 tasks for each stream. One waits to read and one waits to write. A listener has one.
- Why: what one reader has taken, the other does not get, so two of them would mix up a stream. Nobody has shown a good use.
- At the limit: `Busy`, and the task stays as it was.

## error-flag
- Value: 4
- Why: it is no limit but a sign from the system: 1 means that there is something to read, 2 that there is room to write, and from 4 on that the
  connection failed or the other side hung up.
- At the limit: whoever waits for the stream goes on, and the next call of `Net.TCP` says what happened.
