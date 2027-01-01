# Async I/O

`@oberon/async-io` connects `Async` futures to checked host operations.
Use [AsyncIO.Net](src/AsyncIO/Net.ob) for TCP readiness and
[AsyncIO.Files](FILES.md) for file jobs. [Four peers, one loop](#four-peers-one-loop)
is a complete program with deadlines, cancellation and reused connections.
It moves bytes and nothing more: no authentication, no encryption.

## What it needs

- Oberon 1.3 or later. The source uses `WINDOW`.
- An allocating heap, the default arena or `--heap native`. The Host modules
  for sockets, events, files and workers are not available under `--heap none`.
- File jobs and `AsyncIO.Driver` jobs run worker processes. On Linux these
  need Linux 5.9 or later. Sockets alone do not start a process.

The tests have been run on x86-64 Linux only. That says what was tested, not
what is required.

## TCP adapter

The adapter depends on @oberon/stdlib. Ok, End, Again, Closed, Invalid,
Failed, Busy, NoProgress and ProviderError alias IO statuses. Again means
IO.WouldBlock and Invalid means IO.InvalidRange. Full, Stale, Cleanup and
Delivery belong to AsyncIO.Net. Rebuild clients using the migration guide in the repository.
Never compare a raw Host result to an adapter constant.

Sockets can be Host.Net handles or Net.TCP values. Use `Arm` and `Accept`
for a Host.Net.Handle, `ArmStream`, `ArmListener` and `AcceptStream` for a
Net.TCP Stream or Listener. The other calls are the same for both.

Call `T.SetNoDelay(socket, TRUE)` on a connected Host.Net.Handle after a
successful connection or accept. FALSE restores Nagle's algorithm. The
call is synchronous, creates no future and preserves pending watches.
Check T.Ok, T.Closed for a stale socket, T.Busy for a listener, pending
or failed connection, and T.Failed for an option failure. No option is
set implicitly.

One `AsyncIO.Net.Poller` owns one Host.Events set. It tracks at most
`Async.MaxCapacity` simultaneous registrations in fixed storage. Each
registration reserves an Async future. Its positive, nonrepeating ID is
also the event cookie. The caller owns the sockets, payload buffers and
runtime. Use a single authoritative poller and runtime together. Pass
them by VAR and never copy live state. Event copies are harmless and
become stale at completion or cancellation.

Cancel and transfer calls with a different runtime return T.Stale and
leave the registration intact. If the owner has already cancelled and
collected its future, T.Cancel with that owner removes the remaining
watch and reports T.Stale. Detach before closing the socket.

The following fragment uses A for Async and T for AsyncIO.Net. The client
owns an open poller p, runtime rt, an established Host.Net.Handle socket
and a running task. After arming, suspend the task and return control to
the outer loop.

```oberon
IF T.Arm(p, rt, socket, T.Read, future) = T.Ok THEN
  ASSERT(A.Await(rt, task, future, ResumeRead) = A.Ok)
END
```

The outer loop dispatches a matching event. A production loop also routes
other IDs and handles every status.

```oberon
IF T.Wait(p, 0, event) = T.Ok THEN
  IF T.Future(event) = future THEN
    status := T.ReadSome(p, rt, event, buf, 0, LEN(buf), n)
  END
END
```

Only the transfer settles this future. If the socket would block, keep
the registration and wait again. A successful transfer wakes the task
through `A.Next`. Hold its payload in caller-owned storage until the task
has consumed it. For a future without a waiter, use `A.Take` instead.
The public client in the repository demonstrates both patterns.

## Contracts

All operations return INTEGER. Status names below belong to AsyncIO.Net.

- `Open(p)` creates the set. `Pending(p)` counts registrations.
  `Close(p)` reports Busy until every registration has been removed.
  After close, the caller still owns every socket.
- `Arm(p, rt, socket, kind, VAR future)` registers one operation per socket
  per set. Use Read, Write, Connecting or Accepting. On success the socket
  must remain open until completion or cancellation. On refusal the output
  is unchanged, including when capacity is Full or registration fails.
  Use `Host.Net.Listen` for listeners. If Net.Status.FromHost applied to `Host.Net.Connect` returns IO.WouldBlock,
  arm Connecting. Immediate success needs no watch.
- `ArmStream(p, rt, stream, kind, VAR future)` does the same for a Net.TCP
  stream and takes Read, Write or Connecting. Accepting is Invalid.
  `ArmListener(p, rt, listener, VAR future)` arms a Net.TCP listener for
  Accepting. The poller keeps a copy of the handle. The caller still owns
  and closes the socket.
- `Wait(p, timeoutMillis, VAR event)` delivers one readiness hint, including
  errors and hangups. Zero polls. Again means no events, timeout or
  interruption. Only Ok changes event. `Future(event)` returns the ID and
  `Flags(event)` returns the Host.Events bit mask. Readiness may lapse.
- `ReadSome(p, rt, event, VAR dst, start, count, VAR n)` and
  `WriteSome(p, rt, event, src, start, count, VAR n)` attempt one
  nonblocking transfer. Start is a zero-based byte index. Count must be
  positive. An invalid range leaves the watch armed. Only the confirmed
  prefix of n bytes is committed. Zero progress is reported for invalid,
  stale and would-block calls. Source and destination are borrowed only for
  that call. Use distinct outputs and preserve unsent bytes after a short
  transfer. A fresh operation is required for the remaining range.
- `Accept(p, rt, event, VAR stream)` requires an inactive output handle.
  `AcceptStream(p, rt, event, VAR stream)` accepts into a Net.TCP stream.
  Each returns Invalid and leaves the watch armed when the listener was armed
  in the other form. `Finish(p, rt, event)` checks a pending connect. Close a failed stream.
  Again preserves the registration on either call.
- `Cancel(p, rt, future)` unregisters and cancels a pending future. An
  attached task wakes with A.Cancelled. Otherwise collect the future
  with A.Take. Cancel watches before closing sockets or shutting down the
  runtime. If a task or future was already cancelled externally, still
  call T.Cancel to detach its watch before draining the scope.

A definitive result removes the watch. On Ok the A.Succeeded payload is
the transfer count or zero for Finish and Accept. End is EOF and resolves
a read with A.Succeeded and zero bytes. A host failure such as a TCP reset
resolves A.Failed with the normalized IO status. A stale event, wrong operation
kind or cancelled future returns Stale before any transfer. Unknown IDs
cannot unregister later operations.

Cleanup indicates that removing a registration failed. The result still
counts: honor the committed transfer or the accepted connection and collect
the future. The poller keeps the slot, `Pending` counts it and `Close` stays
Busy. Call `Cancel` again with the same future to retry the removal. Ok means
it is gone. A notice that arrives meanwhile makes `Wait` retry as well. It is
never delivered. Closing the socket ends its registration too, so the next
retry succeeds.

The wait set is the exported field `p.set`, so that a test can take a
registration away. The poller remains its only owner.

Delivery means that a transfer could not be published to its future.
Preserve n, stop issuing work and shut down the scope. Never replay an
already committed prefix. No operation retries or loops on would-block.

Outputs of one call must be different variables. Handles and Event records
are copied, so passing the same socket to two calls is safe. Source bytes are
borrowed for the call and never changed.

## Structured socket watches

Use [AsyncIO.Watches](src/AsyncIO/Watches.ob) with Async.Structured when
several producers share one Host.Events set. The driver owns the set,
the caller owns each socket and the adapter owns one Watch record per
registration. Keep that record in place through Take. Pass it by VAR.
The adapter never closes the set or socket and never sleeps.

1. Bind a socket source to the context. Start reserves a scope child
   before adding Read or Write interest. Registration failure rolls back.
   Success returns an Event for Await. Store the original positive cookie
   as the stop route. Supply fresh, strictly increasing cookies across all
   registrations on the set, including reuse.
2. Call Check with the delivered cookie and monotonic nanoseconds before
   a transfer. Only Async.Structured.Ok permits the effect. Change replaces
   readiness interest and its cookie together. The stop route stays fixed.
3. Service cancellation through NextStop or finish directly on disconnect.
   Finish removes the registration before settling. On Pending keep the
   socket and watch, retry Finish with the same result, and allow no more
   transfers. Keep driving the scope until joined.
4. Take delivers one Report. Its result uses Async.Structured outcomes
   and the adapter's reason. Its cleanup retains the first IO removal
   error even after successful retry. A short transfer is application
   progress. Record the exact committed byte count before stopping.

`StartSocket` takes a socket in any form, prepared by `OfHandle`, `OfStream`
or `OfListener` of [AsyncIO.Sockets](src/AsyncIO/Sockets.ob). That module
makes the three forms look alike to the adapters. `Join`, `Change` and `Leave`
manage membership of a wait set, `Accepts` tells whether an interest fits the
form, and `Gone` tells whether a `Leave` result proves the removal. A
`Socket` is a borrowed copy of a handle. It never closes anything.

`T.ReadSome(ctx, w, key, now, dst, n, status)` and `T.WriteSome` are Check and
one transfer in a single call. The function result is an Async.Structured
status. Only Ok means that the socket was tried, and then `status` has the
IO outcome and `n` the confirmed bytes. On any other result `n` is zero
and `status` and the bytes are unchanged. An empty array is Invalid. Pass
`WINDOW(buf, start, count)` for a part of a buffer. After a short write pass
only what follows the first `n` bytes. `Reissue` gives a persistent watch a
new cookie without changing its interest.

## Getting started

The commands below use a Unix shell. Gritpack shows you the
[Oberon](https://oberonlang.org) compiler licence and asks you to accept it.

```sh
curl -fsSL https://get.gritpack.org/install/gritpack | sh
export PATH="$HOME/.frogfish/gritpack/bin:$PATH"
gritpack install oberon
oberon new demo
cd demo
gritpack add @oberon/async-io '=0.1.0'
gritpack add @oberon/stdlib '=1.0.0'
```

Put this in `src/main.ob`. It opens and closes an empty poller and prints
`poller closed`.

```oberon
(* SPDX-FileCopyrightText: Copyright (C) Alexander R. Croft *)
(* SPDX-License-Identifier: MIT *)
MODULE Main;
IMPORT N := AsyncIO.Net, IO, C := IO.Console;
VAR poller: N.Poller;
PROCEDURE main(): INTEGER;
BEGIN
  ASSERT(N.Open(poller) = N.Ok);
  ASSERT(N.Pending(poller) = 0);
  ASSERT(N.Close(poller) = N.Ok);
  ASSERT(C.PrintLine("poller closed") = IO.Ok)
RETURN 0 END main;
END Main.
```

## Four peers, one loop

The client `examples/peers` in the repository runs four TCP connections on one
`AsyncIO.Driver`. The far end, module `Peer`, is a separate process with an
`AsyncIO.Net` poller. The program starts it as a worker job on the same
driver. The sockets are real loopback sockets on ephemeral ports. The payload
is synthetic.

Each session sends one frame and reads one frame, a four-byte length and
200,000 bytes. The program then does the following twice, first with a
cancelled scope and then with a deadline.

1. Three sessions complete. The fourth stays in the middle of its reply.
2. A new session takes over a finished slot. Its peer replies and closes. The
   session keeps writing until the refusal is reported as `IO.Closed`.
3. The stuck session is stopped and its result is collected once.
4. More of the old reply arrives. The driver drops the idle registration.
5. A new session takes over that slot. The old cookie, watch and source are
   refused, and the new request completes.

At the end the peer's own count of connections, frames and bytes has to match.
The ledger shows no timer, registration, operation, task or child, and the
process has as many open descriptors as before.

```sh
oberon run --member examples/peers
```

The order comes from events, never from a delay. The one timed step is the
deadline itself, 50 ms after the other sessions have finished. This example
reads `/proc/self/exe` and `/proc/self/fd`, so it needs Linux. The library
does not.

A write can succeed after the peer has gone. The local system accepts the
bytes and learns of the refusal later. `IO.Ok` on a write never means that
the peer has read anything.

## Running the tests

```sh
git clone https://github.com/frogfishio/oberon-async-io
cd oberon-async-io
gritpack sync
oberon run --member tests/net
oberon run --member tests/files
oberon run --member tests/driver
oberon run --member tests/scale
```

No output and exit status 0 mean that a test passed. A failure names the line
that failed.

## Verification

The loopback client exercises short transfers, half-close, reset, stale
cookies and foreign contexts, with Host.Net and with Net.TCP values. It
deliberately removes a registration before Cancel, ReadSome and Finish,
verifies that join stays blocked, then restores it for cleanup retry. The [file client](FILES.md) uses real worker processes.

## Choosing a wait owner

For socket and task loops import `D := AsyncIO.WatchDriver`. This entry
point has no process imports. Use the same positive configuration bounds,
socket operations and shutdown sequence described below. Register a source
without constructing a pool configuration.

```oberon
ASSERT(D.Open(driver,ctx,config) = D.Ok);
ASSERT(D.Register(driver,ctx,label,source) = D.Ok);
ASSERT(D.AttachSocket(driver,ctx,source,socket,T.Read,connection) = D.Ok)
```

For a Net.TCP value use `D.AttachStream(driver,ctx,source,stream,interest,connection)`
or `D.AttachListener(driver,ctx,source,listener,connection)`. A Net.TCP listener
takes Read only. A Write interest on it returns Invalid.

Keep the socket open until detach succeeds. Retain the source handle for
delayed posts and retirement. For permanent labels use `D.Add(driver,ctx,label)`.
Worker counters stay zero. A borrowed socket and a watch are separate
obligations. Take the watch result before detaching and retiring.

### Dispatcher interface

`AsyncIO.Dispatch` is shared plumbing for the two drivers. Its `Config`
sets source, maintenance, visit and byte budgets. `Owner` checks that the
context owns the open dispatcher. `Find` and `Slot` look up a source;
`Link` points to the resulting `Node`. These are internal driver structures:
keep their ownership within the driver. `Queue` schedules a node, `Update`
refreshes its scheduling summaries, and `Keys` reserves routing keys spaced
by the configured source count.

A worker `Provider` holds a `Projection` of its deadline and immediate work.
An `Attachment` points to that provider, while `Settings` carries its
parallelism. The `Create` and `Dispose` callbacks construct and release it;
`Service` receives `Stop` for cancellation, `VisitSource` for maintenance,
and `Readiness` for a host notification. Applications normally use the
public drivers rather than manipulating these callbacks or nodes.

`NoSpace` is the shared short-destination status; a worker result remains
available for retry after `TakeJob` returns it.

Both entry points own a private [dispatcher](src/AsyncIO/Dispatch.ob).
That module is internal adapter plumbing. Its links and hooks must stay
inside the owning driver. The two public drivers have distinct types.
The package still declares Workers for clients of the process driver.
See the [watch-only entry](src/AsyncIO/WatchDriver.ob) and
driver tests in the repository.

### Renew a persistent timeout

After receiving a timeout on a persistent WatchDriver connection, use
`V.RenewTimeout(driver, ctx, link, scope, deadline, watch, event, report)`.
On Ok inspect the old timeout in report. The watch and event now refer
to a fresh operation with the same socket interest. Use only its next
readiness cookie. Do not call TakeWatch again for the old receipt.
Charge one completion against the same turn budget.

Use the same connection and scope. The registration must still be
installed. A queued notification or parked registration returns Busy.
An active watch returns Pending. Cancellation and successful transfers
are ineligible. Shutdown closes renewal. The inherited deadline and
waiter claim still apply. On refusal the outputs are unchanged. Collect
the old receipt normally when available, then use WatchOn if appropriate.
One-shot watches always require their ordinary cleanup.

### Renew a batch

Use a reusable array of `V.Renewal` with `V := AsyncIO.WatchDriver`.
For each completed persistent watch set connection, scope, deadline and
watch. For example, after handling the primary delivery from TurnBatch,
a client whose labels index its peers can use the extras as follows.

```oberon
FOR i := 0 TO count-1 DO
  rows[i].connection := peers[extra[i].label].link;
  rows[i].scope := root;
  rows[i].deadline := A.Never;
  rows[i].watch := extra[i].watch
END;
rc := V.RenewBatch(driver,ctx,rows,count);
IF rc = V.Ok THEN
  FOR i := 0 TO count-1 DO
    IF rows[i].status = V.Ok THEN
      peers[extra[i].label].watch := rows[i].watch
    ELSE
      (* Keep this handle for retry or ordinary collection. *)
    END
  END
END
```

A batch accepts zero through the smaller of LEN(rows) and maintenance.
Invalid counts, wrong ownership and shutdown leave the array untouched.
Batch Ok means that every requested row was attempted in order. Check
each status. Success returns the old timeout in report and replaces watch
and event. On failure only status changes. A duplicate after a successful
renewal is stale. A failed renewal never rolls back another row. Entries
outside count stay untouched. Consume only the new watch after success.

Use one attempt per completion credit, including refusals. Return to
dispatch before retrying. The driver does not wait, advance the clock
or run tasks during renewal. Reordered and larger batches use the same
checked handles. See the mixed batch test in the repository.

### Bounded watch completions

For timer or cancellation bursts on `AsyncIO.WatchDriver`, supply a reusable
`extra: ARRAY 7 OF V.Completion` and an integer `count`. Use
`V.TurnBatch(driver, ctx, clock, capNs, step, state, extra, count)`.
Handle the usual `Turn` result first. On `Ready`, also process
`extra[0]` through `extra[count-1]` in order. Each entry carries the
source handle, label and detached watch handle. Use
`V.TakeWatch(driver, ctx, extra[i].watch, report)` to collect the typed
receipt exactly once. A waiting task can still hold a claim, so keep
the watch handle for retry on `Busy`. A copied handle becomes stale
after collection. An extra entry never authorizes a socket transfer.

TakeWatch uses Structured.TakeResult to check the producer and event
together. Pending, Busy and Stale leave the report untouched. On Busy
keep the handle until the waiting task has been dispatched.

After normal dispatch, persistent watches can settle together while the
ready queue is empty. The connection retains its registration. A one-shot
watch first needs confirmed socket removal, so it ends the local prefix
and follows the ordinary detach and retry path. Both paths return the
same checked watch handles.

A persistent operation borrows the driver's source node until collection.
Local settlement returns this typed reference and its admission generation.
The driver checks the generation, watch route and exact producer before
returning a completion. The application receives handles only. Renewal
keeps the destination while changing the producer. Source retirement
invalidates previously returned handles, even when a slot is reused.
OS events and cleanup stops still use the route directory.

The ordinary delivery has priority. There are at most
`MIN(LEN(extra), maintenance-1)` additional completions. With a maintenance
budget of one, the driver behaves like `Turn`. A batch ends at another
kind of work or a pending detach. No additional OS wait, task dispatch
or timer promotion pass occurs. The state reflects all completions.
`Ok`, `Pending`, `Stranded` and `Drained` return zero extras.
Rejected turns preserve the count, state and array. Unwritten slots
retain their previous contents. Use distinct output variables.
See the loopback batch client in the repository.

### Worker job operations

With `AsyncIO.Driver`, `Submit` reserves the structured operation before
spawning. A prefix smaller than the request selects paused dialogue.
`JobEvent` exposes its observation event; await it through the owning
context. `Preview` reads provisional bytes without consuming the job, and
`Resume` permits the reserved suffix while the producer remains live.
`CancelJob` requests cancellation; continue driving until the child is
reaped, then use `TakeJob` to collect the result.

## One loop with AsyncIO.Driver

Use [AsyncIO.Driver](src/AsyncIO/Driver.ob) when socket readiness, child
processes and structured tasks must make progress together. See the
driver client in the repository for setup and shutdown.

1. Open an Async.Structured context and call `D.Open(driver, ctx, config)`.
   Keep both records in place. Copying a live driver is unsupported.
   One binding owns dispatch until close. Use one monotonic clock throughout.
2. Use `Add` for fixed labels or `Register` for reusable labels. Each source has one coalescing
   `Post` slot, one borrowed socket watch and optionally a single-worker pool
   (parallelism 1, or 0 to omit). Source records allocate on admission.
   Size context operations for both a job and a watch per active source.
3. Call `D.Turn(driver, ctx, clock, capNs, step, state)`. On `D.Ok` run
   one task step to its next suspension or finish. On `D.Ready` service
   `state.label`. A nonzero cookie requires `CheckWatch` before socket I/O.
   Check job progress too, since notifications can coalesce. Use `Post` to
   continue local work or restore logger credit. `Pending` permits another
   turn. `Stranded` signals unfinished work without a wake source.
4. Keep a socket alive until detach succeeds. Take its report after
   `FinishWatch` or automatic cancellation. The driver retries pending
   removal. Worker previews are provisional. Collect after settlement with
   `TakeJob`. A short destination retains the result for retry.
5. `Shutdown` seals admission and requests cancellation. Continue turns,
   collect every receipt and task, detach persistent sockets, release nested scopes and drain any
   application queues. Once `Drained`, close the driver, then the context.

Reuse the same state record across turns. On `Ok`, `Ready`, `Pending`,
`Stranded` or `Drained` it reports the current ledger. Only `Ready`
carries a source, label and cookie. Other results outside these five
leave the state record untouched. `Inspect` reports the ledger on `Ok`
or `Drained` and clears delivery, wait and visit fields. A turn checks
readiness before waiting and observes the scheduler again after dispatch.
No observation survives into a subsequent turn.

Hosted turns wait at most once, polling immediately for local work.
Positive waits round up to milliseconds. Task and source delivery alternate
under contention. Source dispatch and provider maintenance rotate independently.
Each turn services at most one OS notice, one queued stop, the configured
provider visits and Async maintenance units. The byte budget applies per
pipe transfer. Inspection reads cached totals and the earliest worker deadline.
`OpenSimulated` accepts local posts and simulated time without OS endpoints.
This first profile exposes readiness and jobs. File operations still use
the separate Files adapter.

For more than 128 simultaneous watches, open the structured context with
`Async.Paged.Open` and close it with `Async.Paged.Close`. Reserve operation
credit for every live or uncollected watch and job. Every watch can carry
a deadline. Inspect reports the structured timer count in `armed`.

Call `D.RescheduleWatch(driver, ctx, watch, deadline, now)` to arm or
move a deadline in absolute monotonic nanoseconds. Use `A.Never` to
withdraw the watch deadline while keeping the socket registered. An
earlier scope deadline still applies. An expired or cancelled watch
cannot be revived. Cancelling its scope stops the operation itself.
Direct watch owners can use `AsyncIO.Watches.Reschedule`.

### One socket, successive operations

For a single operation use `StartWatch`. For a connection with many
operations use a registered source and a `D.Connection`. Keep the caller's
socket open and exclusively borrowed through successful detach.

```oberon
ASSERT(D.AttachSocket(driver, ctx, source, socket, T.Read, conn) = D.Ok);
ASSERT(D.WatchOn(driver, ctx, conn, request, T.Read, deadline, watch, event) = D.Ok)
```

Here `T` is AsyncIO.Watches. After a ready turn check the cookie with
`CheckWatch` immediately before each transfer, or let `D.ReadSome` and
`D.WriteSome` do both. They take the watch and cookie, the current time, the
bytes, `n` and `status`, as in [AsyncIO.Watches](#structured-socket-watches). Complete with `FinishWatch`,
or let the scope cancel or time out. Take the report once with `TakeWatch`.
Call `WatchOn` again for a new scope or deadline. Each call produces a new
watch, event and logical cookie. A previous cookie cannot authorize I/O.
`ChangeWatch` switches interest within an operation. The same interest
again only issues a new cookie, without a host call.

- The driver uses one host registration across consecutive operations of
  the same interest. A different interest changes the registration in
  place. Admission failure leaves the existing connection available.
- Between operations no scope or timer credit is needed once the receipt
  has been taken. If the host reports readiness while idle, the driver
  removes interest once to prevent a busy loop. A later watch adds it
  back. Keep the socket exclusively borrowed even while parked.
- An active or uncollected watch blocks `DetachSocket`. After taking the
  last receipt call `D.DetachSocket(driver, ctx, conn)` before closing the
  socket. A host failure retains the borrow for retry. All copies of a
  detached connection become stale. A socket closed too early has already
  left the wait set, and detach reports Ok. An attached connection blocks source
  retirement and final drain, including after `Shutdown`.
- `State.connections` counts borrows and `registered` counts their current
  host memberships. The cumulative `adds`, `changes` and `removes` count
  successful membership transitions on this path. `reused` counts watch
  starts on an existing interest, including the first after attaching.
  One-shot watches and worker registrations are outside these counters.

The lower-level `T.StartOn` is for a wait owner that tracks host membership
itself. Supply the current interest, or zero for an absent registration.
Finish settles this operation while the wait owner remains responsible
for removal. Only translate a host key to the current operation cookie
during a synchronous level-triggered wait. Never cache raw results across
a change of operation. See the loopback tests in the repository.

Use `T.StartTo` with the same arguments followed by a non-NIL
`Async.Structured.Target` and a positive source generation to receive a
borrowed destination on local settlement. Pin that record through renewal
and final collection. Check both destination and generation before calling
`T.Accept`, which checks the producer and rejects duplicate delivery.
The socket test in the repository exercises invalid admission and
exactly-once acceptance.

### Reusing a connection slot

Keep a `D.Source` per dynamic connection. Call
`D.Register(driver, ctx, label, cfg, source)` instead of `Add`. A successful
registration issues a fresh identity. Failure leaves the output unchanged.
`config.sources` bounds concurrent admissions. A label names its current
occupant. For delayed work carry the handle and call
`D.PostSource(driver, ctx, source)`. A ready turn returns that same identity
in `state.source`. A saved label alone cannot establish ownership.

Use `D.Retire(driver, ctx, source)` once the connection is finished.

- `Busy` preserves the source and its queued work. Finish or cancel pending
  operations and take every watch and job receipt, including failures.
  Detach any remaining connection before retrying retirement.
- `Ok` withdraws a queued continuation, releases the supervisor and source
  records and immediately returns one admission credit. Other labels keep
  their handles and FIFO positions. The caller still owns the socket.
- `Stale` rejects a foreign or retired identity. All copies expire together,
  even if the same integer label and internal slot are already occupied again.

Retirement remains available during shutdown. It is optional for sources
kept until driver close. See the driver client in the repository
for refusal, retry and stale handle cases.

### Source indexing and cost

Every label owns one source record with queue links, index links and a
watch. Only labels configured with parallelism one allocate a second
record for supervision at admission. A failed allocation returns
`NoMemory` without claiming the label. Invalid worker configuration also
leaves the slot available for retry. Jobs reuse the same supervisor until
retirement or driver close. Posting, dispatch and index updates allocate no extra
source records. Source count is independent of the
Async limits on simultaneously committed operations and tasks.

| Operation | Source-side work for n admitted labels |
| --- | --- |
| Find by signed label | At most one descent per INTEGER bit |
| Deliver a ready label or coalesce a post after lookup | O(1) |
| Inspect counts and check for eligible maintenance | O(1) |
| Register or retire a source | O(log n) plus bounded label lookup |
| Resolve a handle, stop route or wait cookie | O(1) for fixed-width INTEGER |
| Find the next eligible provider or refresh a deadline | O(log n) |
| Seal admission | O(1) with cancellation propagated on subsequent turns |
| Final Close | O(n) to release all admitted records after drain |

After `Turn` returns `Ready`, the driver keeps one private link to the
delivered source until the next turn, its retirement or close. Follow-up
operations on that slot or label locate the record in O(1). A miss uses
the ordinary index. The bounds above include misses. The link does not
extend a source lifetime or grant authority. Every handle still needs its
original identity, and readiness still needs its current cookie. The link
costs one pointer per driver and does not change FIFO or maintenance order.

A driver-owned directory maps a decoded slot directly to its source. Each
128-entry page is allocated on demand. The first 16,384 slots take a page
index and offset. Higher groups consume one base-128 digit per extra level,
at most seven for a positive 64-bit slot. This is independent of the configured
budget. Registration can return `NoMemory` for a missing directory or page.
Failed admission rolls back its reservation. Retirement unlinks the route
before releasing the source and returns empty pages and directories immediately.
No event or stop lookup allocates. Slot selection never authorizes delivery.
The wait owner and full registration key or stop route still have to match.

The allocation and maintenance index is an AVL tree. Subtree sizes locate a free slot and subtree
summaries carry readiness and the next deadline. A replacement starts above
the highest cookie generation reserved so far in this driver, so a delayed
notification cannot target the new occupant. No retired slot table is kept.
A wait cookie encodes a slot and a generation within one wait set. Keep
the matching watch handle with the cookie. Pass the actual source budget
in `config.sources`. It is the stride between generations, so a larger
budget reduces the generations available per source. Exhaustion returns
`Exhausted` before registration or spawn. Never reuse a cookie manually.

`State.sources` counts admitted labels. On a successful turn, `visits`
counts provider maintenance visits, `lastVisited` identifies the last one
when visits is positive and `probes` counts maintenance search steps
(root checks and cursor navigation). These exclude the single OS notice,
stop delivery, Async operations and index updates. An idle search checks
only the root. Labels enter the FIFO on first readiness. Reposting after
dispatch puts them at the tail. Eligible providers rotate independently
in slot order and receive at most one maintenance visit each per turn.

The scale client in the repository exercises 8,192 labels, sustained
task contention, sparse process readiness, stale job rejection and shutdown.

## Learn more

See [oberonlang.org](https://oberonlang.org) for the language reference.

## Licence

MIT, copyright Alexander R. Croft, published by Frogfish LLC. See [LICENSE](LICENSE).
