# Async I/O

`@oberon/async-io` connects `Async` futures to checked host operations.
Use [AsyncIO.Net](src/Async/Net.ob) for TCP readiness and
[AsyncIO.Files](FILES.md) for file jobs. This package targets the Linux
compiler platform. It has no bundled OS test provider.

## TCP adapter

The adapter depends on @oberon/stdlib. Ok, End, Again, Closed, Invalid,
Failed, Busy, NoProgress and ProviderError alias IO statuses. Again means
IO.WouldBlock and Invalid means IO.InvalidRange. Full, Stale, Cleanup and
Delivery belong to AsyncIO.Net. Rebuild clients using the [migration guide](../oberon-ecosystem/ERROR_HANDLING.md).
Never compare a raw Host result to an adapter constant.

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
The [public client](tests/net/src/Main.ob) demonstrates both patterns.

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
  `Finish(p, rt, event)` checks a pending connect. Close a failed stream.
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

Cleanup indicates that removing a registration failed. Honor any committed
transfer and inspect the future before closing the affected socket.
Delivery means that a transfer could not be published to its future.
Preserve n, stop issuing work and shut down the scope. Never replay an
already committed prefix. No operation retries or loops on would-block.

## Verification

Run the real loopback tests on Linux with Python 3.9+, Gritpack, the
sibling reactor, async and workers packages, and a compiler checkout.

```sh
python3 tests/net/check.py --host
```

Both debug and optimized builds use an ephemeral local port and bounded
waits. The client finishes B while A pauses mid-frame, cancels a watch
after readiness, rejects its stale replay, verifies half-close and short
transfers, induces a reset with unread bytes and serves C on the same poller.

The [file adapter](FILES.md) runs whole-file reads and writes of up to
16,381 bytes in isolated worker processes. Writes truncate the destination
and are non-atomic. Run the real file and worker tests separately.

```sh
python3 tests/files/check.py --host
```
