# @oberon/async-io

One thread looks after many network connections. A task says "go on when there is something to read", and meanwhile the others work. It
brings sockets to [@oberon/async](https://github.com/frogfishio/oberon-async).

Are tasks new to you? Begin with [examples/turns](examples/turns/src/Main.ob): two tasks, one pause and no network. There you learn what a step and a context
are, and how a task says how it goes on. This is a whole server:

```oberon
(* Sends back whatever its clients send, up to 100 of them at a time. Try it: nc 127.0.0.1 7007
   It takes another address as argument. *)
MODULE Main;
IMPORT Async, AsyncIO, IO, IP := Net.IP, TCP := Net.TCP, Process, Console := IO.Console;

CONST MaxClients = 100; Size = 4096; Patience = 30000;   (* milliseconds *)
  Welcome = MaxClients;   (* The context of the task that takes new clients. That of any other task is the number of its client. *)

TYPE Client = RECORD busy, reading: BOOLEAN; stream: TCP.Stream; data: ARRAY Size OF BYTE; first, count: INTEGER END;

VAR tasks: Async.Runtime; poller: AsyncIO.Poller; listener: TCP.Listener; clients: ARRAY MaxClients OF Client;

(* Take a new client, and give it a task. *)
PROCEDURE Greet(step: Async.Step);
VAR i, task, status: INTEGER;
BEGIN
  i := 0; status := IO.Failed;
  WHILE (i < MaxClients) & clients[i].busy DO INC(i) END;
  IF i < MaxClients THEN status := TCP.Accept(listener, clients[i].stream) END;
  IF status = IO.Ok THEN
    clients[i].busy := TRUE; clients[i].reading := FALSE; clients[i].count := 0; ASSERT(Async.Spawn(tasks, i, task) = Async.Ok)
  END;
  IF (status = IO.Ok) OR (status = IO.WouldBlock) THEN
    ASSERT(AsyncIO.AwaitClient(poller, tasks, step, listener, AsyncIO.Never, Welcome) = Async.Ok)
  ELSE   (* No place, or the system has no more files to give. Clients wait in line meanwhile. A real server writes this down if it lasts. *)
    ASSERT(status = IO.Failed); ASSERT(AsyncIO.Sleep(poller, tasks, step, 100, Welcome) = Async.Ok)
  END
END Greet;

(* The client has gone, or said nothing for too long. *)
PROCEDURE Leave(step: Async.Step; VAR client: Client);
VAR result: Async.Result;
BEGIN
  ASSERT(TCP.Close(client.stream) = IO.Ok); client.busy := FALSE;
  ASSERT(Async.Complete(tasks, step, Async.Succeeded, 0) = Async.Ok); ASSERT(Async.Take(tasks, step.id, result) = Async.Ok)
END Leave;

(* Send what is left, or receive something new. *)
PROCEDURE Serve(step: Async.Step; VAR client: Client);
VAR status, n: INTEGER;
BEGIN
  IF step.outcome = Async.Failed THEN status := IO.Failed   (* step.value says why: AsyncIO.TimedOut, for example *)
  ELSIF client.count > 0 THEN
    status := TCP.WriteSome(client.stream, client.data, client.first, client.count, n);
    client.first := client.first + n; client.count := client.count - n
  ELSE status := TCP.ReadSome(client.stream, client.data, 0, Size, n); client.first := 0; client.count := n
  END;
  IF (status # IO.Ok) & (status # IO.WouldBlock) THEN Leave(step, client)
  ELSIF client.count > 0 THEN
    client.reading := FALSE;
    ASSERT(AsyncIO.AwaitWrite(poller, tasks, step, client.stream, AsyncIO.Later(Patience), step.context) = Async.Ok)
  ELSIF client.reading THEN   (* It waited for the same last, so say only "again". *)
    ASSERT(AsyncIO.AwaitAgain(poller, tasks, step, AsyncIO.Later(Patience), step.context) = Async.Ok)
  ELSE
    client.reading := TRUE;
    ASSERT(AsyncIO.AwaitRead(poller, tasks, step, client.stream, AsyncIO.Later(Patience), step.context) = Async.Ok)
  END
END Serve;

PROCEDURE main(): INTEGER;
VAR address: STRING; here: IP.Endpoint; step: Async.Step; task: INTEGER;
BEGIN
  IF Process.ArgumentCount() = 0 THEN address := "127.0.0.1:7007" ELSE ASSERT(Process.Argument(0, address) = Process.Ok) END;
  ASSERT(IP.ParseEndpoint(address, here)); ASSERT(TCP.Listen(listener, here, 64) = IO.Ok);
  ASSERT(Async.Open(tasks, MaxClients + 1) = Async.Ok); ASSERT(AsyncIO.Open(poller) = Async.Ok);
  ASSERT(Async.Spawn(tasks, Welcome, task) = Async.Ok); ASSERT(Console.PrintLine("ready") = IO.Ok);
  WHILE AsyncIO.Next(poller, tasks, AsyncIO.Forever, step) = Async.Ok DO
    IF step.context = Welcome THEN Greet(step) ELSE Serve(step, clients[step.context]) END
  END
RETURN 1
END main;
END Main.
```

Start it, then type `nc 127.0.0.1 7007` in other windows. Every line comes back, in all of them at the same time.

## Getting started

Gritpack shows you the [Oberon](https://oberonlang.org) compiler licence and asks you to accept it.

New here? Add both packages, as below: async-io brings the clock and the network, and its programs use async for the tasks. async alone is for programs
with a clock of their own, such as a simulation.

```sh
curl -fsSL https://get.gritpack.org/install/gritpack | sh
export PATH="$HOME/.frogfish/gritpack/bin:$PATH"
gritpack install oberon
oberon new echo
cd echo
gritpack add @oberon/async-io 1.1.0
gritpack add @oberon/async 1.0.0
gritpack add @oberon/stdlib 1.2.0
```

Put the program above in `src/main.ob` and start it with `oberon run`. Its tasks, `Spawn` and `Complete` come from
[@oberon/async](https://github.com/frogfishio/oberon-async), whose README explains them.

The library needs Oberon 1.2.0 or later. Version 1.1.0 was tested with 1.2.0, 1.4.0 and 1.4.3 on a Mac with Apple silicon, 1.0.0 also on Linux x86-64.

## How it works

Read and write with `Net.TCP` and `Net.UDP` from the standard library, as always. When they say `IO.WouldBlock`, there is nothing to do now, so let the task
wait:

| Call | The task goes on |
|---|---|
| `AwaitRead(poller, tasks, step, stream, deadline, context)` | when there is something to read, or the other side has closed |
| `AwaitWrite(poller, tasks, step, stream, deadline, context)` | when there is room to write, or a connect that you began has ended |
| `AwaitClient(poller, tasks, step, listener, deadline, context)` | when a client wants to connect |
| `AwaitMessage(poller, tasks, step, socket, deadline, context)` | when a message has come to a `UDP.Socket` |
| `AwaitRoom(poller, tasks, step, socket, deadline, context)` | when a `UDP.Socket` has room to send a message |
| `AwaitReadable(poller, tasks, step, handle, deadline, context)` | when a pipe can be read, or a child has ended |
| `AwaitWritable(poller, tasks, step, handle, deadline, context)` | when there is room to write to a pipe |
| `AwaitAgain(poller, tasks, step, deadline, context)` | when the same is ready once more, see [below](#the-same-again) |

`Sleep(poller, tasks, step, milliseconds, context)` lets a task go on after a time. `Yield`, `Await` and `Complete` of `Async` work as always.

`Next` gives the next step, like `Async.Next`, but it waits for the network and for the time. A poller serves one runtime,
from the first call until `Close`, and `Async.Next` says `Async.Invalid` meanwhile, because it would not look at the network.

- `deadline`: `AsyncIO.Later(30000)` is 30 seconds from now, `AsyncIO.Never` waits without a limit. If the time runs out, the task goes on at the same
  context, with `step.outcome = Async.Failed` and `step.value = AsyncIO.TimedOut`. A deadline never comes early,
  but it can come late: `Next` first takes all sockets that are ready.
- "Ready" is a hint. If `ReadSome` or `WriteSome` says `IO.WouldBlock` all the same, wait again.
- `WriteSome` often writes only a part. Keep the rest and wait for room.
- One task can wait to read from a stream while another waits to write to it. A second reader gets `Busy`, and so does a second writer.
- To connect, call `TCP.Connect`. If it says `IO.WouldBlock`, wait with `AwaitWrite`, then call `TCP.Finish`.
- If you close a stream while a task waits for it, the task goes on with `step.value = AsyncIO.Gone`.
- `Stop(poller, tasks, task)` ends the wait of a task. It goes on, with the outcome `Async.Cancelled`.
- `Next` and `Sleep` take a number of milliseconds, `Next` also `Forever`. The waits take a time from `Later`, or `Never`. The wrong
  one of the two is `Async.Invalid`.
- `Next` says `Broken` when the system refuses to let it wait, see [below](#when-next-says-broken).
- When `Accept` fails because too many files are open, let the task sleep a moment, as above. If it waited, it would go on at once, again and again.
- Say how each task goes on, once in every step. If you forget it, the next `Next` says `Async.Forgotten`, and `step.id` says which task it was.

## The same again

A server comes back to the same client again and again. Say `AwaitRead` the first time, and from then on

`AwaitAgain(poller, tasks, step, deadline, context)`

It waits for exactly what this task waited for last: the same stream, and to read if it read. It takes no stream, so you cannot name a wrong one.
The system goes on watching the stream between two waits, and need not be told each time.

- Use it when a task waits for the same thing in a loop, as in the first program. If the task waited for something else in between, such as to write,
  say `AwaitRead` or `AwaitWrite` again.
- Those two are always right, also for the same stream. They only do a little more work.
- It does not matter how the wait before ended, or whether the task slept since. After a time limit, `AwaitAgain` waits on.
- The first `AwaitAgain` changes the poller until `Close`: sockets that are ready together can then come in another order, and some calls of `Next` later.
  [LIMITS.md](LIMITS.md#once-around) says how many. Without it, everything is as in 1.0.0.
- `Async.Invalid`: this task has not waited here yet. A new task never inherits anything from an old one. `Gone`: the stream is closed. `Busy`: another
  task waits for the same now.

## A client with a time limit

A deadline is a point in time. Take it once with `Later` and give the same one to every wait, and it holds for everything together. This task
connects, sends five bytes and receives them again, and its context says how far it is:

```oberon
(* Go on from where the task is, as far as that is possible without waiting. *)
PROCEDURE Talk(step: Async.Step);
VAR status, state, n: INTEGER;
BEGIN
  state := step.context; status := step.value;
  IF step.outcome # Async.Failed THEN
    IF state = Begin THEN status := TCP.Connect(stream, server); state := Connecting
    ELSIF state = Connecting THEN status := TCP.Finish(stream)
    ELSE status := IO.Ok
    END;
    IF (status = IO.Ok) & (state = Connecting) THEN state := Sending END;
    WHILE (status = IO.Ok) & (state = Sending) DO
      status := TCP.WriteSome(stream, data, sent, Count - sent, n); sent := sent + n;
      IF sent = Count THEN state := Receiving END
    END;
    WHILE (status = IO.Ok) & (got < Count) DO status := TCP.ReadSome(stream, back, got, Count - got, n); got := got + n END
  END;
  IF (step.outcome = Async.Failed) OR (status # IO.WouldBlock) THEN
    IF status = IO.Ok THEN n := Async.Succeeded ELSE n := Async.Failed END;
    ASSERT(Async.Complete(tasks, step, n, status) = Async.Ok)
  ELSIF state = Receiving THEN ASSERT(AsyncIO.AwaitRead(poller, tasks, step, stream, deadline, state) = Async.Ok)
  ELSE ASSERT(AsyncIO.AwaitWrite(poller, tasks, step, stream, deadline, state) = Async.Ok)
  END
END Talk;
```

Before the first step, the program says `deadline := AsyncIO.Later(2000)`. The whole of it is [examples/client](examples/client/src/Main.ob).
Start the server above, then `oberon run --member examples/client` in a clone of this repository. It prints `5 bytes are back`. A server
that says nothing gives `no answer within two seconds`.

## Ask and answer over UDP

`AwaitMessage` waits for a message to a `UDP.Socket`. Messages can get lost, so give the wait a deadline and ask again. The client of
[examples/ask](examples/ask/src/Main.ob):

```oberon
PROCEDURE Send;
BEGIN Say("I ask"); ASSERT(UDP.SendTo(client, address, "what?"::bytes, 0, 5) = IO.Ok); deadline := AsyncIO.Later(Patience)
END Send;

(* Ask, and wait for the answer until the deadline. *)
PROCEDURE Talk(step: Async.Step);
VAR answer: ARRAY 100 OF BYTE; from: IP.Endpoint; n, status: INTEGER;
BEGIN
  IF step.context = Ask THEN Send; ASSERT(AsyncIO.AwaitMessage(poller, tasks, step, client, deadline, Answered) = Async.Ok)
  ELSIF step.outcome = Async.Failed THEN
    ASSERT(step.value = AsyncIO.TimedOut); Say("no answer"); Send; ASSERT(AsyncIO.AwaitAgain(poller, tasks, step, deadline, Answered) = Async.Ok)
  ELSE
    status := UDP.ReceiveFrom(client, answer, 0, LEN(answer), from, n);
    IF status = IO.Ok THEN Say("an answer of " + Text.FromInt(n) + " bytes"); ASSERT(Async.Complete(tasks, step, Async.Succeeded, 0) = Async.Ok)
    ELSE   (* a false alarm; the deadline stays *)
      ASSERT(status = IO.WouldBlock); ASSERT(AsyncIO.AwaitAgain(poller, tasks, step, deadline, Answered) = Async.Ok)
    END
  END
END Talk;
```

A socket nearly always has room for one more message, so call `UDP.SendTo` at once. If it says `IO.WouldBlock`, wait with `AwaitRoom`.
`oberon run --member examples/ask` runs the client and its server in one program.

## Files

`IO.Files` stops all tasks until the disk is ready. `AsyncIO.Files` does not. A few copies of your program, the helpers, do the file work, and only the
task that asked waits for it. Three things change in the program:

```oberon
IMPORT Async, AsyncIO, Files := AsyncIO.Files;
...
  IF ~Files.Serve() THEN                                      (* 1. first in main: a helper stays in here *)
    ...
    ASSERT(Files.Open(files, poller, tasks, 2) = Async.Ok);   (* 2. two helpers, VAR files: Files.Helpers *)
    REPEAT
      status := Files.Next(files, poller, tasks, AsyncIO.Forever, step);   (* 3. in the place of AsyncIO.Next *)
      IF status = Async.Ok THEN Do(step) END
    UNTIL status # Async.Ok;
    ASSERT(status = Async.Empty);
    ASSERT(Files.Close(files, poller, tasks, 10000) = Async.Ok)
  END
```

Do not print and do not read standard input before `Serve`. If you forget it, `Open` says `Files.NotServed` and starts nothing. If you call `AsyncIO.Next` out of
habit while helpers are open, it says `AsyncIO.Reserved` and does nothing; so does `AsyncIO.Close`. A task then asks for a job in its step, and takes the result in a later one:

```oberon
  Load: ASSERT(Files.ReadAll(files, tasks, step, "notes.txt", 1000000, AsyncIO.Later(5000), Loaded) = Async.Ok)
| Loaded:
  IF step.outcome = Async.Succeeded THEN ASSERT(Files.Take(files, step, result) = Async.Ok)   (* result.data: BYTES *)
  ELSE Say(Files.Explain(step))   (* step.value = IO.Files.Missing, for example *)
  END
```

`Take` fills a `Files.Result`, a variable of your program: `VAR result: Files.Result`.

| Field | Holds |
|---|---|
| `data` | what was read, a value of type `BYTES`. Empty if the job wrote or failed. |
| `bytes` | how many bytes were read or written |
| `status` | `IO.Ok`, or what `IO.Files` returned |
| `report` | the report of `IO.Files`, of type `IO.Files.Report` |

All content is `BYTES`. This is how to make and to read it:

```oberon
IMPORT Text, Bytes, Managed := Bytes.Managed;
VAR data: BYTES; line: STRING; block: ARRAY 100 OF BYTE; all: Bytes.Range; at, first: INTEGER;
...
  data := BYTES("buy milk\n"::bytes);                          (* from a text in the program, *)
  data := Text.Encode(line);                                  (* from a STRING, in UTF-8, *)
  ASSERT(Managed.Freeze(block, 10, data) = Managed.Ok);       (* or from the first 10 bytes of an array *)
  data := data + Text.Encode("and bread\n");

  IF Text.Decode(result.data, line, at) # 0 THEN Say("no UTF-8 at byte " + Text.FromInt(at)) END;   (* to a STRING *)
  IF LEN(result.data) > 0 THEN first := result.data[0] END;   (* one byte *)
  all.start := 0; all.count := LEN(result.data);              (* into an array that has room for it *)
  IF all.count <= LEN(block) THEN ASSERT(Managed.CopyFrom(result.data, all, block, 0)) END
```

| Call, always with `files, tasks, step, path` first and `deadline, context` last | The job |
|---|---|
| `Read(..., offset, count, ...)` | reads up to 65536 bytes (`MaxPart`) from there. Fewer come only at the end of the file, none behind it. |
| `ReadAll(..., limit, ...)` | reads the whole file. If it has more than `limit` bytes, the value is `IO.Files.TooLarge`. |
| `Replace(..., data, durable, ...)` | writes the whole file. Afterwards it has the old content or the new one, never a mixture. |
| `Append(..., data, durable, ...)` | writes up to 65536 bytes at the end, and makes the file if there is none. |

`durable` is `Files.Quick` or `Files.Durable`. Durable waits until the system says that the data is on the disk (`fsync`). On macOS a disk can still keep
it in a memory of its own, which a power cut empties. For a new file `Append` does not promise that its name survives a power cut; `Replace` includes the name.

[examples/files](examples/files/src/Main.ob) is a whole program: one task ticks while another writes a file and reads it back.

### How a job ends

`step.outcome` is `Async.Succeeded`, and `step.value` is the number of bytes. Or it is `Async.Failed`, and `step.value` says why:

| `step.value` | Means |
|---|---|
| a reason of `IO.Files` | The failure of `IO.Files`, unchanged. `Take` gives its whole report. |
| `AsyncIO.TimedOut` | The deadline came. The job was to read, or it still waited, so nothing was written and nothing will be. |
| `Files.Uncertain` | The job was to write, and a helper had it when the deadline came or the helper died. Perhaps it was written, perhaps it still will be. |
| `Files.Lost` | The helper died. Nothing was written. |
| `Files.NoHelper` | No helper got ready, so nothing was done. Mostly `main` does something else before `Serve`. |

- **Uncertain** means that nobody knows. The library never writes a second time by itself. To find out, read the file: a job for the same path waits until
  the uncertain one has ended. If a doubled line would do harm, use `Replace`, which you can repeat.
- A failure of `IO.Files` can leave something behind. A failed `Append` may have written a part, and `result.bytes` says how much. After a failed `Replace`,
  `result.report.publication` says which content is there. It is the new one if only its way to the disk is in doubt.
- `Take` the result in the step that brings it. The next `Next` forgets it, and results that nobody takes need no care.
- `Files.Stop(files, tasks, task)` ends a wait. The outcome is `Async.Cancelled`, and the value 0 if nothing was written, or `Uncertain`. `Async.Cancel` ends
  the task itself, and `Async.Resume` lets it go on without a result. In each case, a job that still waits is then never done, and one that a helper has goes on.

### Order

Jobs for the same path are done in the order in which they were asked for, whether by one task or by many. Only jobs that read go on at the same time. Jobs for
different paths are not ordered. A path is compared as text: `a` and `./a`, or a file and a link to it, count as different. Use one spelling.

A job that waits lets later ones for other files pass, so one slow file holds up others only when all helpers are busy. There is room for 1024 jobs.
Then the calls say `Async.Full`, and the task still runs: let it `Sleep` and try again.

### Helpers

- Each helper takes a place in the runtime, so open that with as many more. `Async.Active` counts them.
- If a helper dies, only its own job fails, and a new one starts for the next job.
- `Close(files, poller, tasks, patience)` lets the helpers end the writes that they have, at most for so many milliseconds. It kills the rest and returns when no process is
  left. All tasks stand still meanwhile. Tasks that waited go on, and you call `AsyncIO.Next` again.
- If the last writes matter, end the program with `Close` and not with Ctrl-C: the system sends that to the helpers too, and they die at once.
- Paths are relative to the folder in which the program was started, as with `IO.Files`.
- With @oberon/workers in the same program: `IF ~Files.Serve() & ~Workers.Serve(Work) THEN`.

[LIMITS.md](LIMITS.md#helpers-in-rare-cases) says what happens when a disk hangs, when the program dies, when `Open` says `CannotStart` or `InHelper`, and more.

## Pipes and children

A second process is started with `Host.Workers`: `Spawn` gives a handle of the child, one of its output and one of its input. `AwaitReadable` waits for the end
of the child, and the other tasks go on. The core of [examples/child](examples/child/src/Main.ob), in which another task ticks meanwhile, and
then closes `input`, because this child runs until its input ends:

```oberon
PROCEDURE AwaitEnd(step: Async.Step);
BEGIN ASSERT(AsyncIO.AwaitReadable(poller, tasks, step, child, AsyncIO.Never, Ended) = Async.Ok)
END AwaitEnd;
...
    Start: ASSERT(Workers.Spawn(child, output, input, program, "child") = 0); AwaitEnd(step)
  | Ended:
    ASSERT(step.outcome = Async.Succeeded); status := Workers.Reap(child, code);
    IF status = NotYet THEN AwaitEnd(step)
    ELSE
      ASSERT(status = 0); Say("the child ended with status " + Text.FromInt(code)); ASSERT(code = 7);
      ASSERT(Workers.Close(output) = 0); End(step)
    END
```

`Reap` collects the status of the child, once. It answers 3, here called `NotYet`, when the child has not quite ended: now and then the system names the end
a moment too early. Then wait again. If somebody else collects the child while a task waits, the task goes on with `Gone`.

- **A child of `Host.Children`** has no pipes. Wait for it in the same way, then call its `Wait` with 0 milliseconds. There 2 means: not yet.
- **The output of a worker** is ready when there is something to read, or when the worker has closed it. Wait with `AwaitReadable`, then call `ReadSome`.
- **The input of a worker** is ready when there is room, or when the worker has closed it or has ended. Wait with `AwaitWritable`, then call `WriteSome`, which
  says so if the pipe is closed.

What can never be ready is `Broken`, such as reading from the input of a worker. [LIMITS.md](LIMITS.md#never-ready) has the whole list, and a word about
connections of `Host.Net`.

## What stops all tasks

There is one thread, so while a step works or waits inside a call, all tasks stand still, and nothing says so. `ReadSome`, `WriteSome`, `Accept` and
`Connect` of `Net.TCP` never wait. The calls of `IO.Files` do, and `Sync` most of all, because it waits until the disk has everything.
A file on another computer can take as long as it likes. [AsyncIO.Files](#files) does this work in other processes.

## All cores

One thread uses one core. To use more, start several processes that serve the same address: replace `TCP.Listen` with `TCP.ListenShared`, and
Linux shares the clients out. [examples/cores](examples/cores/src/Main.ob) does that. It starts four processes, watches them, says how
one has ended, and starts it again after a second. The processes share nothing, and the clients of a process that ends are lost. macOS gives all clients to one of them.

## Size

Declare a poller at module level, as above: then it takes memory only for the sockets that are waited for. In a procedure Oberon would take
all of its address space, many megabytes, from the heap at every call. [LIMITS.md](LIMITS.md) says how many tasks can wait.

## When Next says Broken

Then the system refused to let it wait this time. That can be over at the next call. The loops in the examples end then, and the
program ends with an error, which is right for a small one. A loop ends well only with `Async.Empty`: nobody waits any more. A program that must go on
does this:

1. Do other work if there is some, then call `Next` again. The tasks and their deadlines are kept, and it goes on by itself once the system gives in.
2. If it still says `Broken` after a few tries in a row, close the poller and report the error. Never call it in a loop without an end, because nothing
   rests there.

```oberon
REPEAT
  status := AsyncIO.Next(poller, tasks, AsyncIO.Forever, step);
  IF status = Async.Ok THEN tries := 0; Do(step) ELSE INC(tries) END
UNTIL (status # Async.Ok) & (status # AsyncIO.Broken) OR (tries = 5);
IF status # Async.Empty THEN Say(AsyncIO.Describe(status)) END   (* An error. Close the poller. *)
```

[LIMITS.md](LIMITS.md#refused) says when this can happen.

## What the calls return

`Describe` gives a text for each. The statuses of [`Async`](https://github.com/frogfishio/oberon-async#what-the-calls-return) are used too:

| Status | Means |
|---|---|
| `Async.Ok` | Done. With any other status, nothing was changed, except that `Next` lets tasks go on, and that a wait that is `Broken` can end the wait of another task for the same. |
| `Async.Empty` | From `Next`: nothing to do within the limit. With `Forever`: nobody sleeps or waits for the network, so nothing will ever happen by itself. |
| `Async.Forgotten` | From `Next`: the task of the step before was not told how to go on. |
| `Async.Invalid` | The poller is not open, or it serves another runtime. The step is not the one that the task does now. A deadline is no time from `Later`, or a number of milliseconds is outside 0 to 2147483647. `Stop`: the task does not wait for the network. `AwaitAgain`: the task has not waited yet. |
| `Async.Closed` | From `Next`: the runtime was shut down. |
| `Async.Full` | 65536 tasks wait already. A socket that the system does not give back takes a place, too, see [LIMITS.md](LIMITS.md#refused). |
| `Busy` | Another task waits for the same. |
| `Gone` | The stream, listener, socket or handle is closed. |
| `Reserved` | From `Next` and `Close`: a library has taken over the poller. Call its `Next`, and close it first. `AsyncIO.Files` does this, see [Files](#files). |
| `Broken` | The system refused, for example because the program has too many files open. [LIMITS.md](LIMITS.md#refused) says what then holds. Or a handle can never be ready for this, such as the wrong end of a pipe. |

`TimedOut`, `Gone` and `Broken` also come as `step.value`, when the outcome of a step is `Async.Failed`.

## For authors of libraries

A library can take over a poller and do work of its own in some steps, as `AsyncIO.Files` does. `Reserve` gives it a key, and only with that key `NextReserved` gives
the next step, until `Release`. Meanwhile `AsyncIO.Next` says `Reserved`, so the program calls the `Next` of the library.

```oberon
status := AsyncIO.NextReserved(poller, tasks, key, AsyncIO.Forever, own, step)
```

`own` is the number of waits that are there only for the library, such as one for a process that may stay silent. When no other wait is left and no task sleeps,
`NextReserved` says `AsyncIO.Idle` at once, and the loop of the program can end. Say 0 if there is none, and -1 if the library itself still has something to do for the program.
[examples/library](examples/library/src/Lines.ob) is a whole one.

## Running the tests

```sh
git clone https://github.com/frogfishio/oberon-async-io.git
cd oberon-async-io
gritpack sync
oberon run --member tests
oberon run --member tests/files
oberon run --member tests/files-workers
oberon run --member tests/pipes
oberon run --member tests/handles
oberon run --member tests/model
oberon run --member tests/full
```

Exit status 0 means that every test passed. A failure names the line that failed. `tests/full` opens files until the system gives no more, so
type `ulimit -n 256` before. `oberon run --member benchmarks` prints the times beside silent connections;
10000 of them need `ulimit -n 21000`. The load test is `benchmarks/server` and `benchmarks/load`; the first lines of each say how to start it.

[tests/files/run.capt](tests/files/run.capt) runs the tests of files from outside, each with a limit of time. It also tests what a program cannot do for itself: files without
permissions, a pipe with a name, a program that forgot `Serve`, and a look at the processes that are left. Its first lines say how to start it. It needs Captain 1.1.0 or later.

One more test opens no socket. It puts a host of its own under a private copy of the library, which decides what is ready, in which order, and what is
refused, and compares version 1.0.0 with this one, step by step. It needs Captain 1.1.0 or later, and the folders
`oberon-stdlib`, `oberon-async` and `oberon-reactor` beside this one:

```sh
captain build tests/simulation/check.capt -o /tmp/check.capb
captain run /tmp/check.capb simulation repository="$PWD" packages="$PWD/.." oberon="$(command -v oberon)" scratch=/tmp options= --allow-exec --allow-write /tmp --log /tmp/check.runlog
```

`tests/retirement` does the same for one question: what if the system refuses to change what it watches?

```sh
captain build tests/retirement/check.capt -o /tmp/retirement.capb
captain run /tmp/retirement.capb retirement repository="$PWD" packages="$PWD/.." oberon="$(command -v oberon)" scratch=/tmp options= --allow-exec --allow-write /tmp --log /tmp/retirement.runlog
```

With `faults part=1 parts=1` in the place of the second `retirement`, it takes one safeguard after the other out of the copy, and the test must notice each time.

`sh tests/statuses/statuses.sh "$PWD/.." "child library files readme"` puts wrong statuses into the examples, one after the other, and looks whether each is noticed.

## Licence

MIT, see [LICENSE](LICENSE).
