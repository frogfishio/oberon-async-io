#!/bin/sh
# cores.sh PROGRAM: starts the server with several processes. Each client is served by one of them. On Linux more than one takes clients, and when
# one is killed, another serves in its place and a new one starts.
# It waits as long as it takes, unless a process ends that nobody killed. Whoever runs this sets a limit, as bar.sh does.
command -v nc >/dev/null || { echo "not available here: nc" >&2; exit 1; }
out=$(mktemp -d) || exit 1
trap 'for p in $parent $(pgrep -f "127.0.0.1:$port"); do kill $p 2>/dev/null; done; rm -r "$out"' EXIT
# Several of these scripts can run at once, so each takes a port of its own.
port=$((10000 + $$ % 7000 * 3)); "$1" 127.0.0.1:$port >"$out/log" 2>&1 & parent=$!
killed=0
# Every failure is told in this one way. What the parent says about a server that has ended can come later than the client that misses its answer.
fail() { echo "$1"; echo "the servers said:"; cat "$out/log"; exit 1; }
well() { [ "$(grep -c "has ended" "$out/log")" -le $killed ] && kill -0 $parent 2>/dev/null; }
ready() { until [ "$(grep -o ready "$out/log" | wc -l)" -ge $1 ]; do well || fail "fewer than $1 were ready"; sleep 0.1; done; }
# Has the server ended a connection that its client still holds? /proc says so, where there is one.
hungup() { grep -qi ":$(printf %04X $port) 08 " /proc/net/tcp 2>/dev/null; }
# Client $1 says a line, and stays until it has two: the name of its process, and its own. Its nc is ended here, since not every nc ends with its input.
client() (
  mkfifo "$out/in$1"; : >"$out/a$1"; nc 127.0.0.1 $port <"$out/in$1" >"$out/a$1" & nc=$!; exec 3>"$out/in$1"; echo "client $1" >&3
  while [ "$(wc -l <"$out/a$1")" -lt 2 ] && well && kill -0 $nc 2>/dev/null && ! hungup; do sleep 0.1; done
  kill $nc 2>/dev/null; wait $nc 2>/dev/null
)
answered() { [ "$(sed -n 2p "$out/a$1")" = "client $1" ] || fail "client $1 got: $(cat "$out/a$1")"; }
ready 4   # processes
all=
for i in $(seq 40); do client $i & all="$all $!"; done
wait $all
for i in $(seq 40); do answered $i; sed -n 1p "$out/a$i" >>"$out/who"; done
well || fail "one has ended"
[ "$(uname)" = Linux ] || exit 0
[ "$(sort -u "$out/who" | wc -l)" -gt 1 ] || fail "one process took all clients"
killed=1; kill -9 "$(pgrep -P $parent | head -1)"
ready 5; client 41; answered 41
grep -q "has ended by signal 9" "$out/log" || fail "how it was killed is not said"
