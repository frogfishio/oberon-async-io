# AsyncIO.Files

Run bounded whole-file operations in isolated Linux worker processes.
The parent uses a nonblocking pipe pair, readiness set and process handle
per operation. Each worker owns its file descriptor. No background thread,
foreign shim or borrowed caller array crosses the process boundary.

## Worker executable

Build a trusted, dedicated helper with `@oberon/async-io` as a dependency.

```oberon
MODULE Main;
IMPORT Files := AsyncIO.Files;
PROCEDURE main(): INTEGER;
RETURN Files.Serve()
END main;
END Main.
```

Pass its explicit executable path as `helper`. The worker receives the
file path as its single argument and reads exactly one request on stdin.
A read request is byte 1. A write request is byte 2, a two-byte big-endian
length and the exact payload. The worker verifies the frame and EOF
before opening a file. A successful read returns raw bytes on stdout;
a write returns no payload. Use stderr for diagnostics. Only expose this
entry point to callers authorized to read and truncate files.

## Parent API

Each successful launch records the owning runtime. Poll with a foreign runtime
returns Async.Invalid without touching the job. Keep polling with the owner
until Active is false, even if the future has already been cancelled and
collected. Only then reuse the operation. Cancel(op) remains an explicit
request by the holder of the operation to stop the helper.

Import `A := Async` and `F := AsyncIO.Files`. Use one zero-initialized
`F.Operation` per in-flight request. Pass it by VAR, never copy an active
operation and always poll it with its original `A.Runtime`. The operation
holds a bounded Workers.Job with one input and one output buffer.

- `F.Read(op, rt, helper, path, future)` requests up to F.Limit (16,381)
  bytes. A larger file fails without delivering a partial value.
- `F.Write(op, rt, helper, path, src, used, future)` snapshots the first
  used bytes. A negative or out-of-bounds count returns A.Invalid. A
  payload above F.Limit returns A.Full. Empty writes are valid.
- Both return A.Ok once admitted to the runtime and replace the caller's
  INTEGER future ID. Refusal preserves the future output and previously
  available result. A failed worker launch resolves an admitted future
  immediately. Process creation includes a synchronous exec handshake.
- `F.Poll(op, rt, timeoutMillis)` advances one operation with at most one
  bounded readiness wait. Pass zero for nonblocking progress. Continue
  while `F.Active(op)` is true, even after cancellation. A.Pending means
  more work. A.Ok means cleanup is complete. A.Invalid rejects an inactive
  operation or a timeout outside 0 through 2147483647.
- `F.Cancel(op)` requests hard cancellation. Keep polling until inactive
  to reap the child and deliver A.Cancelled. Cancellation via A.Cancel or
  runtime shutdown also requires polling to reclaim the process resources.
- Use `A.Take(rt, future, result)` or await the future. A.Succeeded carries
  a byte count. A.Failed carries a Host.Files reason or a module code
  (LaunchFailed, ProtocolError, TooLarge or Interrupted). An unexpected
  helper exit may also deliver its raw exit code. A.Cancelled carries zero.
- `F.Copy(op, future, dst, written)` copies the successfully read prefix
  into a caller byte array. A.Full preserves destination and written for
  retry. A.Invalid rejects an unavailable or stale result. Reusing the
  operation for another admitted request invalidates the previous bytes.

Write uses OpenTruncate. Once the file is open, cancellation or failure
can leave an empty, partial or complete file. Do not infer rollback from
a cancelled future. Atomic replacement, streaming and worker pooling are
separate work. Apply application deadlines and bound active operations.

## Real-file verification

Run from the package root.

```sh
python3 tests/files/check.py --compiler /path/to/oberon --host /path/to/platform
```

The isolated test executable doubles as its own helper. The public client
exercises two concurrent operations, exact-limit binary round trips,
short-output retry, missing and oversized files, invalid counts, stale
copies, launch failure, both cancellation paths and zero-length files.
Python independently verifies the written bytes after each run.
