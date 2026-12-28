# What remains

- UDP sockets, and the pipes and processes of @oberon/workers. The system could watch them in the same way.
- Files: a call that reads, writes or syncs stops all tasks. A worker process could do it, and the task would wait for its answer. The poller cannot
  watch such a process yet.
- Speed: each wait tells the system about its socket and takes it back afterwards. At 1000 connections that is about a third of the time for an answer.
  A socket could stay with the system between two waits. For that, `Host.Events` must say, without asking the system, whether a socket is in the
  set, for what and with which cookie. The cookie then names the place, so the search for the second task on one stream is no longer needed either.
  To keep in mind:
  - Another task may use the same stream, and a task may go from one stream to another and back. The place comes from the cookie, never from the task.
  - A socket without a waiter that gets data would wake the loop again and again. Take it out after the first such event.
  - When a reader goes on and a writer still waits, or the other way round, the interest must shrink to what is left.
  - `Next` says `Empty` when nothing can happen any more. Sockets without a waiter do not count there.
  - Sockets without a waiter take places. Take them out before a wait is refused with `Full`.
  - A cancelled task leaves its socket without a waiter. A closed socket leaves the set by itself, and its place must become free.
  - If a change of the interest fails, nothing is certain. Take the socket out, whatever that answers, and put it in again.
- If the system can not be asked that way: `AwaitAgain(poller, tasks, step, deadline, context)`, which waits once more for what the task waited for last. It
  takes no stream, so none can be confused, and only tasks that use it leave their socket with the system. `Invalid` if the task has not waited yet, `Gone`
  if the stream is closed. A server would say `AwaitRead` once and `AwaitAgain` in its loop.
- Many events for one call of the system, and one look at the clock for each turn. Both gain much less than the point above.
