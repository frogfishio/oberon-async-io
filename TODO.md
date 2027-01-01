# AsyncIO · typed socket waits and bounded file completion

Phase 4 · @oberon/async-io already depends on @oberon/async, @oberon/workers. Host bindings come from the compiler. The explicit @oberon/stdlib dependency supplies Net.Status and IO. Keep Async independent of this adapter.

## Work in order

- [x] Check Async.Identity before cancellation, socket transfer and file polling. Preserve cleanup after the owning runtime collects a cancelled future.
- [x] Arm Net.TCP streams and listeners beside Host.Net handles, in the poller, the watches and both drivers.
- [x] Keep a poller slot until its registration is proved gone. Cancel and Wait retry.
- [ ] Give the fixed-profile poller deadlines. Async has no NextDeadline or AwaitUntil yet, and they belong there. The structured drivers have deadlines today.
- [ ] Bound file concurrency and use zero-time Poll per job in a shared loop. OpenTruncate may have committed bytes before cancellation.

## Acceptance

- [x] Extend `tests/net/src/Main.ob` with a paused A, a completed B, stale readiness after slot reuse and a wrong-runtime Cancel. Pending counts and caller outputs must survive rejection.
- [x] Fail the removal after a committed read and keep both the count and the slot.
- [x] Send only the remaining suffix after a short write. Expire a deadline, collect it once and end with zero watches.
- [x] Take the byte away after its readiness notice. The read reports would-block and the watch stays armed.
- [x] Reject wrong-runtime Poll before touching the worker and test owner cleanup after collection.
- [ ] Extend `tests/files/src/Main.ob` with cancellation during a write. Reap every helper and preserve the original outcome. The current file payload cap is 16,381 bytes.

## Wrong-runtime regression

The regression is now part of [the socket client](tests/net/src/Main.ob) and
[the file client](tests/files/src/Main.ob). Run both from the package directory.

```sh
cd ../oberon-ecosystem/bar
./bar record async-io behaviour faults
```

Before the fix, Cancel with a foreign runtime returned Stale and dropped the
owner's watch. The same call now leaves one pending watch. The owner can
cancel it or accept a ready connection. Polling a file through the wrong
runtime returns Invalid and leaves the original transfer active. Both
adapters recognize the owner even after it takes the cancelled result.

## Residiuum · P11

- [x] Run four sessions on one loop, with one stuck in its reply, cancelled and expired, and its slot reused. See `examples/peers`.
- [ ] Repeat it over an encrypted session. This package moves plain bytes only.

See the [dependency gates](../oberon-ecosystem/specifications/RESIDIUUM.md).
