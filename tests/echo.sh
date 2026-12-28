#!/bin/sh
# echo.sh PROGRAM: starts the echo server and sends it text from three clients at once, one of them silent in between. Each must get back its own.
command -v nc >/dev/null || { echo "not available here: nc" >&2; exit 1; }
out=$(mktemp -d) || exit 1
trap 'kill $server 2>/dev/null; rm -r "$out"' EXIT
# Several of these scripts can run at once, so each takes a port of its own, and another one if somebody has it.
try=0
while :; do
  port=$((10000 + ($$ + try) % 7000 * 3)); "$1" 127.0.0.1:$port >"$out/log" 2>&1 & server=$!
  i=0; until grep -q ready "$out/log" || ! kill -0 $server 2>/dev/null; do i=$((i + 1)); [ $i -lt 100 ] || break; sleep 0.1; done
  grep -q ready "$out/log" && break
  kill $server 2>/dev/null; try=$((try + 1)); [ $try -lt 5 ] || { cat "$out/log"; exit 1; }
done
(echo one; sleep 2; echo two; sleep 1) | nc 127.0.0.1 $port >"$out/a" &
a=$!
(i=0; while [ $i -lt 20000 ]; do echo "line $i of a long text"; i=$((i + 1)); done >"$out/long"; cat "$out/long"; sleep 1) | nc 127.0.0.1 $port >"$out/b" &
b=$!
(echo quick; sleep 1) | nc 127.0.0.1 $port >"$out/c"
wait $a $b
[ "$(cat "$out/a")" = "one
two" ] && [ "$(cat "$out/c")" = quick ] && cmp "$out/long" "$out/b" && kill -0 $server
