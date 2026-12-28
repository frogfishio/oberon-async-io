#!/bin/sh
# cores.sh PROGRAM: starts the server with several processes. Each client is served by one of them. On Linux more than one takes clients, and when
# one is killed, another serves in its place and a new one starts.
command -v nc >/dev/null || { echo "not available here: nc" >&2; exit 1; }
out=$(mktemp -d) || exit 1
trap 'for p in $parent $(pgrep -P $parent); do kill $p 2>/dev/null; done; rm -r "$out"' EXIT
# Several of these scripts can run at once, so each takes a port of its own.
port=$((10000 + $$ % 7000 * 3)); "$1" 127.0.0.1:$port >"$out/log" 2>&1 & parent=$!
i=0; until [ "$(grep -o ready "$out/log" | wc -l)" -ge 4 ]; do i=$((i + 1)); [ $i -lt 100 ] || { cat "$out/log"; exit 1; }; sleep 0.1; done
all=
for i in $(seq 40); do (echo "client $i"; sleep 1) | nc -w 2 127.0.0.1 $port >"$out/a$i" & all="$all $!"; done
wait $all
for i in $(seq 40); do
  [ "$(sed -n 2p "$out/a$i")" = "client $i" ] || { echo "client $i got:"; cat "$out/a$i"; exit 1; }
  sed -n 1p "$out/a$i" >>"$out/who"
done
[ "$(uname)" = Linux ] || exit 0
[ "$(sort -u "$out/who" | wc -l)" -gt 1 ] || { echo "one process took all clients"; exit 1; }
kill -9 "$(pgrep -P $parent | head -1)"
i=0; until [ "$(grep -o ready "$out/log" | wc -l)" -ge 5 ]; do i=$((i + 1)); [ $i -lt 100 ] || { cat "$out/log"; exit 1; }; sleep 0.1; done
(echo again; sleep 1) | nc -w 2 127.0.0.1 $port >"$out/a"
[ "$(sed -n 2p "$out/a")" = again ]
