# AsyncIO · typed socket waits and bounded file completion

Phase 4 · @oberon/async-io already depends on @oberon/async, @oberon/workers and oberon-host. The explicit @oberon/stdlib dependency supplies Net.Status and IO. Keep Async independent of this adapter.

## First typed client to enable

```oberon
IMPORT A := Async, N := AsyncIO.Net, TCP := Net.TCP;
VAR p: N.Poller; rt: A.Runtime; stream: TCP.Stream; id, task, rc: INTEGER;
BEGIN
  (* Given an open poller, its runtime, a live stream and a running task. *)
  rc := N.ArmStream(p, rt, stream, N.Read, id);
  IF rc = N.Ok THEN
    IF A.Await(rt, task, id, 1) # A.Ok THEN rc := N.Cancel(p, rt, id) END
  END
```

On a failed Await, take any independently cancelled future and handle cleanup errors. On successful Await, the driver waits for readiness and invokes ReadSome with a live writable range. Only a successful transfer or terminal operation resolves the future.

```oberon
PROCEDURE ArmStream*(VAR p: Poller; VAR rt: A.Runtime; VAR s: TCP.Stream;
                     kind: INTEGER; VAR future: INTEGER): INTEGER;
PROCEDURE ArmListener*(VAR p: Poller; VAR rt: A.Runtime; VAR l: TCP.Listener;
                       VAR future: INTEGER): INTEGER;
PROCEDURE AcceptStream*(VAR p: Poller; VAR rt: A.Runtime; event: Event;
                        VAR s: TCP.Stream): INTEGER;
```

## Work in order

- [x] Check Async.Identity before cancellation, socket transfer and file polling. Preserve cleanup after the owning runtime collects a cancelled future.
- [ ] Extend Watch with a typed stream or listener copy. Use TCP.Watch, WatchListener and matching removals. Preserve raw Arm for existing callers while migrating clients. Preserve TCP.Busy as IO.Busy. Never translate an already normalized result twice. Treat Again as an armed retry. Remember successful accept ownership and byte progress even on Cleanup or Delivery.
- [ ] Detach currently loses its slot on removal failure. Retain retryable cleanup or poison and rebuild the set. Budget shared task and future slots before arming. Do not close a caller's socket or retain byte arrays. Use one registration per socket initially. A full output ring pauses reads.
- [ ] Use Async.NextDeadline and AwaitUntil when available. Round positive submillisecond delays up for Host.Events.Wait, cap at 2147483647 ms and recheck the clock after interruption. Run ready work first. Bound file concurrency and use zero-time Poll per job in a shared loop. OpenTruncate may have committed bytes before cancellation.

## Acceptance

- [x] Extend `tests/net/check.py` with a paused A, a completed B, stale readiness after slot reuse and a wrong-runtime Cancel. Pending counts and caller outputs must survive rejection.
- [ ] Inject would-block after readiness and cleanup failure after a two-byte write. Send just the remaining suffix. Expire a timer during a readable event and observe one completion, zero watches.
- [x] Reject wrong-runtime Poll before touching the worker and test owner cleanup after collection.
- [ ] Extend `tests/files/check.py` with cancellation during a write. Reap every helper and preserve the original outcome. The current file payload cap is 16,381 bytes.

## Wrong-runtime regression

The regression is now part of [the socket client](tests/net/src/Main.ob) and
[the file client](tests/files/src/Main.ob). Run both from the package directory.

```sh
python3 tests/net/check.py --compiler "$COMPILER" --host "$HOST"
python3 tests/files/check.py --compiler "$COMPILER" --host "$HOST"
```

Before the fix, Cancel with a foreign runtime returned Stale and dropped the
owner's watch. The same call now leaves one pending watch. The owner can
cancel it or accept a ready connection. Polling a file through the wrong
runtime returns Invalid and leaves the original transfer active. Both
adapters recognize the owner even after it takes the cancelled result.

## Residiuum · P11

- [ ] Expose typed stream registration and cancellation without raw handle access. Multiplex four client sessions on one poller. Stall one mid-reply while three complete. Race deadline and readiness with partial ciphertext pending. Preserve n through cleanup, avoid resending bytes, and prove a late event cannot complete the next request. Verify no watches remain after shutdown.

See the [dependency gates](../oberon-ecosystem/specifications/RESIDIUUM.md).
