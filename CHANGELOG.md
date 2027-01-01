# Changelog

## 1.1.0

- New: `AsyncIO.Files` reads and writes files while the other tasks go on. A few copies of the program do the work.
- `Reserve`, `NextReserved` and `Release` are only for libraries that take over a poller, as `AsyncIO.Files` does. `Reserve` gives a `Key`, and only that key
  fits. Meanwhile `Next` and `Close` say `Reserved`. `NextReserved` is told how many tasks wait only for the library itself, and says `Idle` when no others are left.
- `AwaitAgain` waits once more for what the task waited for last. The system goes on watching the stream in between, so it need not be told
  before and after each wait.
- `AwaitMessage` and `AwaitRoom` wait for a socket of `Net.UDP`.
- `AwaitReadable` and `AwaitWritable` wait for pipes and children of `Host.Workers` and `Host.Children`. The wrong end of a pipe is
  `Broken` at once. Nothing can be written to a child: macOS says `Broken` at once, on Linux the task hears it when the child has ended. Its status
  stays for whoever calls `Reap`. `AwaitWritable` also waits for a connection that `Connect` of `Host.Net` has begun.
- [examples/child](examples/child/src/Main.ob) waits for the end of a second process while another task goes on.
- [examples/library](examples/library/src/Lines.ob) shows how a library takes over a poller.
- It needs @oberon/stdlib 1.2.0.

Programs for 1.0.0 need no change. As long as nobody calls `AwaitAgain` on a poller, and the system refuses no change of what it watches, it gives the same
statuses, steps, outcomes and values in the same order as 1.0.0, apart from the repaired faults below. The first `AwaitAgain` that says `Async.Ok`
changes this until `Close`:

- Tasks whose sockets are ready at the same time can go on in another order.
- A task whose socket is ready can go on some calls of `Next` later, but never hears `TimedOut` because of that. [LIMITS.md](LIMITS.md#once-around)
  says how many.
- `Gone` can come some calls of `Next` later, because sockets that are watched for a task between two waits are checked too.

These faults of 1.0.0 are repaired, with or without `AwaitAgain`. [LIMITS.md](LIMITS.md#refused) says what holds now:

- When the system refused to stop watching a socket that nobody waited for, `Next` called it again and again without an end, and a new wait for that
  socket said `Broken`. Now `Next` gives the other tasks their turn, and tries again after 10 ms at most. A new wait for that socket is accepted once the
  system says that it watches it.
- When a second task came for the same stream and the system refused, the first one could wait for ever. Now the system is asked again for the first one, and
  if it refuses that too, the task goes on with `Async.Failed` and the value `Broken`.
- When the system refused such a change while `AsyncIO` looked for a stream that is watched already, a later wait could be put to another stream.
- When somebody let a waiting task go on with `Async.Resume`, and it then waited for something else, what it had waited for before could still wake it. Now the old
  wait ends when the task goes on, whatever it waits for next, here or in another library.
- When 65536 tasks had waited and some of them were cancelled, a new wait could say `Async.Full` for a moment.

## 1.0.0

- The first version: tasks of @oberon/async wait to read from a stream, to write to it, or for a client, each with a time limit.
