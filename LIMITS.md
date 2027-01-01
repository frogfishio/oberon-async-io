# Limits

## directory
- Value: 128
- Why: Directory pages and branching use this allocation granularity; the tree grows as needed. This is an implementation choice, not an admission limit.
- At the limit: Additional pages are allocated.

## integer
- Value: 9223372036854775807
- Why: This is the signed 64-bit integer maximum used by identities and deadlines.
- At the limit: Identity allocation reports exhaustion instead of reusing an identity.

## batch
- Value: 8
- Why: The dispatcher uses a fixed local settlement chunk and recent cache. This bounds temporary storage, not total watches.
- At the limit: Larger settlement batches continue in chunks; renewals outside the recent cache use the slot directory.

## endpoints
- Value: 3
- Why: A worker has three host endpoints: input, output and exit.
- At the limit: Each endpoint has its own registration.

## keys
- Value: 5
- Why: Before spawning, the driver reserves five keys in a source-specific stride: the first is the job route and subsequent keys cover endpoint registrations, including an input revision after resume.
- At the limit: Key exhaustion is reported rather than reusing an identity.

## frame
- Value: 3
- Why: The file worker protocol has an operation byte and a two-byte big-endian length. Its overall payload limit inherits Workers.Limit.
- At the limit: Requests exceeding the available frame are rejected.

## timeout
- Value: 2147483647
- Why: The host wait interface accepts signed 32-bit milliseconds.
- At the limit: Larger timeouts are invalid.

## exit-status
- Value: 255
- Why: Worker exit reasons occupy one byte.
- At the limit: An out-of-range reason is reported as Interrupted.

The Net poller also inherits Async.MaxCapacity from the fixed-profile Async runtime. Structured drivers instead use caller-chosen source and maintenance budgets. The file protocol and this fixed Async profile remain architecture constraints.
