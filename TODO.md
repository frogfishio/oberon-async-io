# What remains

- Files: `AsyncIO.Files` reads and writes them. Left out until somebody needs it:
  - Remove, rename, list a folder, ask for the size. They wait for the disk too.
  - Sync a file by itself. `Durable` syncs what the same job has written.
  - A file that stays open between jobs, and writing in the middle of one.
  - End a job that hangs. Killing its helper would leave an `Append` half done.
  - `AsyncIO.Next` could look after the helpers itself. Then no program would need `Files.Next`. But `AsyncIO` would have to import `AsyncIO.Files`, so every
    program would hold the code for files.
- `Process.Children` and the crews of @oberon/workers keep their handles to themselves, so a task can wait only for a child of `Host.Workers` or
  `Host.Children`. A bridge as in `Net.UDP` (`Watch`, `Modify`, `Unwatch`) would open them without showing the handle.
- A handle does not say which one it is. So a second task on one stream costs a search, also when the first one has ended and its stream is still
  watched. If `Host.Events` could say, without asking the system, whether a socket is in the set, for what and with which cookie, the cookie would name
  the place, and the search would go. `AwaitRead` on the same stream could then leave it in the set too, as `AwaitAgain` does.
- Many events for one call of the system. `Next` stops looking when it is once around (LIMITS.md); with many events that has to be thought through anew.
