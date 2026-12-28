# @oberon/async-io

One thread looks after many network connections. A task says "go on when there is something to read", and meanwhile the others work. It
brings sockets to [@oberon/async](https://github.com/frogfishio/oberon-async).

```oberon
(* Sends back whatever its clients send, up to 100 of them at a time. Try it: nc 127.0.0.1 7007
   It takes another address as argument. *)
MODULE Main;
IMPORT Async, AsyncIO, IO, IP := Net.IP, TCP := Net.TCP, Process, Console := IO.Console;

CONST MaxClients = 100; Size = 4096; Patience = 30000;   (* milliseconds *)
  Welcome = MaxClients;   (* The context of the task that takes new clients. That of any other task is the number of its client. *)

TYPE Client = RECORD busy: BOOLEAN; stream: TCP.Stream; data: ARRAY Size OF BYTE; first, count: INTEGER END;

VAR tasks: Async.Runtime; poller: AsyncIO.Poller; listener: TCP.Listener; clients: ARRAY MaxClients OF Client;

(* Take a new client, and give it a task. *)
PROCEDURE Greet(step: Async.Step);
VAR i, task, status: INTEGER;
BEGIN
  i := 0; status := IO.Failed;
  WHILE (i < MaxClients) & clients[i].busy DO INC(i) END;
  IF i < MaxClients THEN status := TCP.Accept(listener, clients[i].stream) END;
  IF status = IO.Ok THEN
    clients[i].busy := TRUE; clients[i].count := 0; ASSERT(Async.Spawn(tasks, i, task) = Async.Ok)
  END;
  IF (status = IO.Ok) OR (status = IO.WouldBlock) THEN
    ASSERT(AsyncIO.AwaitClient(poller, tasks, step, listener, AsyncIO.Never, Welcome) = Async.Ok)
  ELSE   (* No place, or the system has no more files to give. Clients wait in line meanwhile. *)
    ASSERT(AsyncIO.Sleep(poller, tasks, step, 100, Welcome) = Async.Ok)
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
  IF step.outcome = Async.Failed THEN status := IO.Failed   (* step.value is AsyncIO.TimedOut *)
  ELSIF client.count > 0 THEN
    status := TCP.WriteSome(client.stream, client.data, client.first, client.count, n);
    client.first := client.first + n; client.count := client.count - n
  ELSE status := TCP.ReadSome(client.stream, client.data, 0, Size, n); client.first := 0; client.count := n
  END;
  IF (status # IO.Ok) & (status # IO.WouldBlock) THEN Leave(step, client)
  ELSIF client.count > 0 THEN
    ASSERT(AsyncIO.AwaitWrite(poller, tasks, step, client.stream, AsyncIO.Later(Patience), step.context) = Async.Ok)
  ELSE ASSERT(AsyncIO.AwaitRead(poller, tasks, step, client.stream, AsyncIO.Later(Patience), step.context) = Async.Ok)
  END
END Serve;

PROCEDURE main(): INTEGER;
VAR address: STRING; here: IP.Endpoint; step: Async.Step; task: INTEGER;
BEGIN
  IF Process.Argument(0, address) # Process.Ok THEN address := "127.0.0.1:7007" END;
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
gritpack add @oberon/async-io 1.0.0
gritpack add @oberon/async 1.0.0
gritpack add @oberon/stdlib 1.0.0
```

Put the program above in `src/main.ob` and start it with `oberon run`. Its tasks, `Spawn` and `Complete` come from
[@oberon/async](https://github.com/frogfishio/oberon-async), whose README explains them.

The library needs Oberon 1.2.0 or later. It was tested on Linux x86-64 and on a Mac with Apple silicon.

## How it works

Read and write with `Net.TCP` from the standard library, as always. When it says `IO.WouldBlock`, there is nothing to do now, so let the task
wait:

| Call | The task goes on |
|---|---|
| `AwaitRead(poller, tasks, step, stream, deadline, context)` | when there is something to read, or the other side has closed |
| `AwaitWrite(poller, tasks, step, stream, deadline, context)` | when there is room to write, or a connect that you began has ended |
| `AwaitClient(poller, tasks, step, listener, deadline, context)` | when a client wants to connect |

`Sleep(poller, tasks, step, milliseconds, context)` lets a task go on after a time. `Yield`, `Await` and `Complete` of `Async` work as always.

`Next` gives the next step, like `Async.Next`, but it waits for the network and for the time. A poller serves one runtime,
from the first call until `Close`, and `Async.Next` says `Async.Invalid` meanwhile, because it would not look at the network.

- `deadline`: `AsyncIO.Later(30000)` is 30 seconds from now, `AsyncIO.Never` waits without a limit. If the time runs out, the task goes on at the same
  context, with `step.outcome = Async.Failed` and `step.value = AsyncIO.TimedOut`. A deadline never comes early,
  but it can come late: `Next` first takes all sockets that are ready. When 10000 were ready at one moment, that took 50 to 110 ms on a busy Linux
  machine.
- "Ready" is a hint. If `ReadSome` or `WriteSome` says `IO.WouldBlock` all the same, wait again.
- `WriteSome` often writes only a part. Keep the rest and wait for room.
- One task can wait to read from a stream while another waits to write to it. A second reader gets `Busy`, and so does a second writer.
  The second task costs a search the first time: 8 µs with 30 streams, 27 µs with 480. After that, the poller mostly remembers the place.
- To connect, call `TCP.Connect`. If it says `IO.WouldBlock`, wait with `AwaitWrite`, then call `TCP.Finish`.
- If you close a stream while a task waits for it, the task goes on with `step.value = AsyncIO.Gone`.
- `Stop(poller, tasks, task)` ends the wait of a task. It goes on, with the outcome `Async.Cancelled`.
- `Next` and `Sleep` take a number of milliseconds, `Next` also `Forever`. The waits take a time from `Later`, or `Never`. The wrong
  one of the two is `Async.Invalid`.
- When `Accept` fails because too many files are open, let the task sleep a moment, as above. If it waited, it would go on at once, again and again.
- Say how each task goes on, once in every step. If you forget it, the next `Next` says `Async.Forgotten`, and `step.id` says which task it was.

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

## What the calls return

`Describe` gives a text for each. The statuses of [`Async`](https://github.com/frogfishio/oberon-async#what-the-calls-return) are used too:

| Status | Means |
|---|---|
| `Async.Ok` | Done. With any other status, nothing was changed, except that `Next` lets tasks go on. |
| `Async.Empty` | From `Next`: nothing to do within the limit. With `Forever`: nobody sleeps or waits for the network, so nothing will ever happen by itself. |
| `Async.Forgotten` | From `Next`: the task of the step before was not told how to go on. |
| `Async.Invalid` | The poller is not open, or it serves another runtime. The step is not the one that the task does now. A deadline is no time from `Later`, or a number of milliseconds is outside 0 to 2147483647. `Stop`: the task does not wait for the network. |
| `Async.Closed` | From `Next`: the runtime was shut down. |
| `Async.Full` | 65536 tasks wait already. |
| `Busy` | Another task waits for the same. |
| `Gone` | The stream or listener is closed. |
| `Broken` | The system refused, for example because the program has too many files open. |

`TimedOut` and `Gone` also come as `step.value`, when the outcome of a step is `Async.Failed`.

## What stops all tasks

There is one thread, so while a step works or waits inside a call, all tasks stand still, and nothing says so. `ReadSome`, `WriteSome`, `Accept` and
`Connect` of `Net.TCP` never wait. The calls of `IO.Files` do. On Linux, on a disk of the machine itself:

| Call | All tasks stand still for |
|---|---|
| open a file | 20 to 30 µs |
| read or write what is in memory already | about 5 µs for 8 KB |
| read from the disk | up to 5 ms for 64 KB |
| `Sync` | 20 to 40 ms |

So reading a small file is seldom a problem, and `Sync` always is. A file on another computer, or a pipe with a name, can take as long as it
likes. Leave such work to another process.

## All cores

One thread uses one core. To use more, start several processes that serve the same address: replace `TCP.Listen` with `TCP.ListenShared`, and
Linux shares the clients out. [examples/cores](examples/cores/src/Main.ob) does that. It starts four processes, watches them, and starts one again
when it has ended. The processes share nothing, and the clients of a process that ends are lost. macOS gives all clients to one of them.

## Speed and size

The load test: each connection sends 64 bytes, waits until they are back, and sends again at once. The server is one process, the load
program another. It ran six times on Linux x86-64 with 16 cores. The computer was full: 17 to 29 programs wanted to run at any time, and ours
came last.

| Connections | Answers a second | Half of them within | 99 of 100 within | Memory of the server |
|---|---|---|---|---|
| 100 | 22000 to 41000 | 1.3 to 3.6 ms | 5 to 14 ms | 4.6 MB |
| 1000 | 21000 to 39000 | 13 to 27 ms | 30 to 84 ms | 5.8 MB |
| 10000 | 22000 to 33000 | 161 to 245 ms | 262 to 601 ms | 18 MB |
| 10000, one question a second each | 10000, which is all | 0.7 to 8.4 ms | 9 to 66 ms | 18 MB |

On an Apple M1 at work with other things: 100 connections got 6000 to 28000 answers a second, 1000 got 22000, and 5000 got 24000, with 13 MB.

The long times in the first three rows are the length of the line: everybody asks again at once, and one thread answers. In the last row it was busy
half of the time. Four processes gave 76000 answers a second to 10000 connections. The memory includes 1 KB for each client that is the server's own.

One client sends single bytes while the others are silent, on the same computer. The time is for one wait, one write and one read:

| Silent connections | One byte | Wake-ups and processor time in 10 seconds of silence |
|---|---|---|
| 1 | 20 µs | none |
| 1000 | 30 µs | none |
| 4000 | 38 µs | none |
| 10000 | 38 µs | none |

Declare a poller at module level, as above: then it takes memory only for the sockets that are waited for. In a procedure Oberon would take
8.4 MB from the heap at every call. [LIMITS.md](LIMITS.md) says how many tasks can wait.

## Running the tests

```sh
git clone https://github.com/frogfishio/oberon-async-io.git
cd oberon-async-io
gritpack sync
oberon run --member tests
oberon run --member tests/full
```

Exit status 0 means that every test passed. A failure names the line that failed. `tests/full` opens files until the system gives no more, so
type `ulimit -n 256` before. `oberon run --member benchmarks` prints the times beside silent connections;
10000 of them need `ulimit -n 21000`. The load test is `benchmarks/server` and `benchmarks/load`; the first lines of each say how to start it.

## Licence

MIT, see [LICENSE](LICENSE).
