# Limits

As many tasks can wait as a runtime can hold, 65536 (`Async.MaxCapacity`). `Async.Spawn` and `Async.Start` say `Full` first. A poller takes many
megabytes of address space. Declared at module level, it only uses memory for the most sockets and tasks that were in use at one time. Declared in a
procedure, all of it is taken from the heap at every call.

The system has a limit of its own: a program may often open only 1024 files on Linux, 256 on macOS. `ulimit -n` shows and changes it. macOS allows no
program more than about 10000.

**Very many sockets ready at one moment.** `Next` first takes all sockets that are ready, then gives the next step. With thousands of them one call
takes noticeably longer. The steps after it come without that delay. A sleeping task can go on later by that
much. The reason: a task that waits again puts its socket behind all others. If `Next` took only a few, such a socket could stay behind for ever, and
its task would hear `TimedOut` although data is there.

**Windows** was not tested.

# Never ready

These are no limits. What can never be ready is `Broken` at once, on every system.

- Which: reading from the input of a worker, and writing to its output or to a handle of `Host.Net` that listens.
- A child: nothing can be written to it either. macOS says so at once, with `Broken`. On Linux the task waits until the child has ended, and then its step has
  the outcome `Async.Failed` and the value `Broken`. The status of the child stays for whoever calls `Reap`.
- Why the difference: Linux does not refuse to watch a child for writing, and `Host` does not say whether a handle is a child or a connection that has begun. For such a connection, when `Connect` of `Host.Net` has said
  3 (not yet), `AwaitWritable` is right: the step comes when the connection stands or has failed, and `Finish` says which.

# Helpers in rare cases

- After six helpers in a row that ended without doing a job, the library tries once a second
  at most, and only if there is work. Until then jobs end with `NoHelper`.
- A helper whose disk hangs is not killed, because that could tear an `Append` in the middle. It keeps its place until the system lets it go on. Other helpers do the
  other files. If no task waits for anything any more, `Next` says `Async.Empty` at once although such a helper still has a job. So the loop in README.md ends, and `Close`
  gives the helper the time that you choose.
- If the system refuses to watch the pipe of a helper, the library looks at the pipe itself, at least every 100 ms. No job is lost, and no helper is killed for that.
- If your program alone dies, each helper ends the job of which it has all data, and then itself. A `Replace` that arrived only in part leaves the old file.
- Ctrl-C and a closed terminal are different: the system sends such a signal to the helpers too, and they die at once. A job to write can then be lost, or an
  `Append` can be done in part. A `Replace` still leaves the old content or the new one. If the last writes matter, end the program in another way, with `Close`.
- If a helper is killed during a `Replace`, its unfinished file with a name of its own can stay beside yours.
- With Oberon 1.2.0, `IO.Files` waits without an end when it opens a pipe with a name (`mkfifo`), and then the helper is not free any more. Take 1.3.1 or later if a
  path can name one: there the job fails with `IO.Files.Unsupported`.
- Oberon 1.2.0 on a Mac cannot link a program with @oberon/workers and `--release`. That too needs 1.3.1 or later.
- Paths are relative to the folder in which the program was started, as with `IO.Files`. The data can be any bytes. A path is a STRING, so a file whose name is not
  valid UTF-8 cannot be named.
- A helper is started from the file of your program. Its own name is all that the system tells, so if you start the program under a false name, `Open` says
  `CannotStart`. `OpenWith` takes the path of the program itself, under any name, or of a link to it. It refuses another file with `CannotStart`, also a script that
  starts your program: the program would not know that it is a helper, and would run as if the user had started it. `Open` also says `CannotStart` if
  standard input, output or error of your program is closed, because the system then starts no helper. A service without a terminal should have them open to `/dev/null`. A new version under the same path must not replace the file while the old one runs.
- The argument `--oberon-async-io-file-helper` is reserved for helpers, but alone it makes no helper: these also get a name of their own, with `/.//./` before the last part.
  A program that somebody starts with only this argument runs as always, but `Open` says `InHelper`, so it cannot start itself again and again.

# The numbers

## most-milliseconds
- Value: 2147483647 milliseconds (24 days)
- Why: the system takes no more. A larger number is a mistake anyway, such as a time in the place of a number of milliseconds.
- At the limit: `Next` and `Sleep` say `Async.Invalid`. `Forever` has no end.

## taking-turns
- Value: 16 tasks, 8 sockets, 128 sockets
- Why: after 16 tasks `Next` looks at the sockets again, so that tasks which are always ready do not hold them up. The system does not say that a
  stream was closed in the same program, so `Next` also checks 8 sockets with each look, and up to 128 when no task can go on. More of either would
  cost processor time.
- At the limit: nothing is refused, but `Gone` can be late. A call of `Next` checks all sockets, up to 128, only before it waits. If it finds a task
  that can go on, or if its limit is 0, it checks 8 at most, and none if fewer than 16 tasks have gone on since the last look. So with more than 8
  sockets, `Gone` can come some calls later: each look checks the next 8. With more than 128 sockets, even a call that waits does not check all of
  them each time, and `Gone` comes later the more there are. After the first `AwaitAgain`, the sockets that are watched for tasks between two waits
  count too. You lose nothing if you close a stream only when no task waits for it.

## once-around
- Value: 3
- Why: it matters only after the first `AwaitAgain` on a poller. From then on the system goes on watching a socket whose task has been woken, so it
  can name that socket again before the task had its turn. The systems put a socket behind all others when they have named it, so then `Next` has seen
  all that were ready, and stops looking. But no system promises that order. So after 3 such looks in a row, and always when a deadline is due,
  `Next` looks until the system has nothing more to name.
- At the limit: nothing is refused. The sockets that nobody waits for at that moment are not watched any more, and are watched again when a task waits.
- What follows: as long as nobody has called `AwaitAgain`, at most 16 calls of `Next` pass over a task whose socket is ready. After that it can be 33,
  because a socket whose watch was changed during a look can be left for the next one. If a system named sockets in another order, it would be 67.
  `tests/simulation` holds `Next` to these numbers. No task hears `TimedOut` because of this.

## refused
- Value: 3 rounds, 10 ms
- Why: the system can refuse to stop watching a socket, or to watch it for something else. We have never seen it, but the calls of the system allow it.
  Then nobody knows what is still watched, so the library asks again until the system says yes. Such a socket can be ready the whole time.
  `Next` passes over it. It stops looking when such a socket has come 3 times again, and nothing else came between.
- Which Oberon: on a Mac, Oberon before 1.4.3 did not watch a socket any more once such a change was refused; from 1.4.3 on it still watches as before. The
  library counts on neither, so it is right with both.
- Why 3: the system may name such a socket more than once before all others had their turn, such as once to read and once to write. With 1 or 2, `Next` could stop before it saw a
  socket that is ready for a task.
- At the limit: if no task can go on then, `Next` waits for the time alone, 10 ms at most, looks at all sockets again, and asks the system again. So
  beside a refused socket that is ready, another one can be served up to 10 ms late.
- What follows for the time: a look calls the system more often, up to 4 times for each socket that is watched, and up to 22 times for each refused one that
  is ready. In each look it is asked once for each of these to stop. While no task can go on, there is a look every 10 ms, so with very many sockets this
  keeps the processor busy, and steps and time limits come later.
- What follows for a wait: it is only accepted if the system says that it watches. Otherwise it says `Broken`. If a second task comes for the same
  stream and the system refuses, it hears `Broken`, and the first one is still watched, or goes on with `Async.Failed` and the value `Broken`. So
  a wait that is refused can end the wait of another task for the same stream.
- What follows for a stream: the system can also refuse to stop watching a stream that it does not watch any more. As long as it does, this poller cannot
  use that stream, and each wait for it says `Broken`. Close the stream, or use another poller.
- What follows for a listener: there is no way to ask the system whether it still watches one. So a listener that it did not give back says `Broken` until
  it does.
- What follows for the room: such a socket keeps its place. So `Full` can come although fewer than 65536 tasks wait. Each new wait that finds
  no room tries to get the places back. `Close` ends all of it.
- What is left: to find a stream that is watched already, and to wait for the time alone, there is a second set of the system. If that one refuses, too,
  a new one is made and only then the old one closed, which needs 1 more open file for a moment. Until then a wait for something that another task waits for already can be
  `Broken`. If the system also refuses to make a new one, `Next` waits with the first set. If something is ready in both that the system does not
  give back, `Next` says `Broken` at once, because it has nothing to wait with. Do other work if there is some, then call `Next` again: all tasks and their
  time limits are kept, and it goes on by itself once the system gives in. If it still says `Broken` after a few tries in a row, close the poller and
  report the error. Never call it in a loop without an end, because nothing rests there.

## reader-and-writer
- Value: 2 tasks
- Why: what one reader has taken, the other does not get, so two of them would mix up a stream. Nobody has shown a good use.
- At the limit: `Busy`, and the task stays as it was.
- What it costs: a second task on the same stream can cost a search, because a handle does not say which stream it is.
- Which: for each stream, UDP socket or handle, one that waits to read and one that waits to write. A listener has one.

## error-flag
- Value: 2, 4
- Why: these are no limits but signs, and they are added up. 1 means to read, 2 to write, and 3 both. So a number from 2 on says that somebody waits to write. What the system says about a
  socket has the same signs, and from 4 on the connection failed or the other side hung up.
- At the limit: whoever waits for the stream goes on, and the next call of `Net.TCP` says what happened.

## asked-again
- Value: 10 times
- Why: a task waits to write to a child or to a connection that `Connect` of `Host.Net` has begun. `Host` does not say which of the two it is. When it is
  ready to read, and nothing is said about writing, one more question to the system settles it. The system can refuse to answer.
- Why 10: such a refusal, for example because the program has too many files open, is often over soon. But the task must not wait for ever.
- At the limit: the step has the outcome `Async.Failed` and the value `Broken`. The status of the child and the answer of `Finish` are still there.
- When: once in each look at the sockets, with 10 ms between them if nothing else can be done.

## file-helpers
- Value: 16 helpers (`Files.MaxHelpers`)
- Why: each is a process, and nobody has shown a need for more.
- At the limit: `Open` says `Async.Invalid`.
- How many: you say it in `Open`, at least 1.

## file-jobs
- Value: 1024 jobs (`Files.MaxJobs`)
- Why: without a limit, a disk that hangs would fill the memory. A job to write keeps its data until it is done. While a helper is free, `Next` looks through the jobs that
  wait, so many more would take time from the other tasks.
- At the limit: `Read`, `ReadAll`, `Replace` and `Append` say `Async.Full`, and the task still runs. Let it sleep and try again.
- Which: all that wait, that are being done, or that have a result which the task has not seen yet.

## file-block
- Value: 65536 bytes
- Why: data goes to and from a helper in blocks of this size, so that no file, however large, holds up the other tasks for long, and a helper never has more than one
  in memory. `Open` takes two blocks for each helper from the heap. A program that never opens helpers has one block. It is also the most for one `Read` or `Append`
  (`Files.MaxPart`): a helper has all of the data before it writes the first byte at the end of a file.
- At the limit: `Read` and `Append` say `Async.Invalid`. `ReadAll` and `Replace` have no limit of their own, but the whole content is in the memory of your program.
  You set the limit of `ReadAll` in each call. For a larger file, `Read` part by part.

## file-path
- Value: 4096 bytes in UTF-8
- Why: the systems take no longer ones: 1024 bytes on macOS, 4096 on Linux.
- At the limit: the job fails with `IO.Files.InvalidPath`, which is also what `IO.Files` says about a path that is too long for the system.

## file-starts
- Value: 30000, 5 helpers, 1000, 100, 2 (all others in milliseconds)
- Why: a helper has little to do before it is ready, so only a program that does not call `Serve` first takes so long. A program that cannot start must not be started again
  and again as fast as possible. A helper that has closed its output is about to end; if it does not, it is killed. `Next` looks at least every 100 ms, and more often at
  first, whether such a helper is gone, and at a pipe that the system refuses to watch. `Files.Close` goes on when the system names the end of a helper. Its
  status can come a moment later, so then `Close` looks every 2 ms, and also if the system refuses to watch the helper, gives no set to watch with, or
  refuses to wait with it.
- At the limit: waiting jobs end with `Files.NoHelper`.
- Which: all but the 5 are milliseconds. A new helper has 30 seconds until it must be ready. 5 in a row may end without doing a job, and after the next one there is one start in a second. A helper has 1 second to go by
  itself. 100 ms and 2 ms lie between two looks.

## file-turns
- Value: 20
- Why: `Files.Next` works for the helpers also when its own time is over, because a step may come out of that. After 20 pieces of such work it comes back.
- At the limit: `Files.Next` says `Async.Empty` a little early. The next call goes on with the work.
- No limit: when the deadline of a job comes, the library itself reads what the helper has sent, until there is nothing at that moment, and only then ends the
  job. So an answer that has arrived counts, however busy the other tasks are. If a helper sends a large file as fast as it is read, all tasks wait
  for that, at most until the `limit` of `ReadAll` is reached.

## messages-to-helpers
- Value: 3, 40 bytes, 48 bytes
- Why: each message to or from a helper begins with 40 bytes: four signs, numbered 0 to 3, then the version, the kind, two bytes of 0, and four numbers of 8 bytes. The
  report of `IO.Files` at the end of a job is six numbers of 8 bytes, which are 48.
- At the limit: nothing a caller can meet. The program and its helpers are the same file, so both know these sizes.

## search-for-the-program
- Value: 64 bytes, 2 bytes
- Why: before a helper is started, the library looks in the file for the argument of helpers. It has fewer than 64 characters. The first 2 bytes tell a script, which
  begins with `#!`.
- At the limit: nothing a caller can meet.
