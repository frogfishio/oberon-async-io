#!/bin/sh
# echo.sh PROGRAM: starts the echo server and sends it text from three clients at once, one of them silent in between. Each must get back its own.
# A client stays until it has all of it, however long that takes, or until the server has ended. Whoever runs this sets a limit, as bar.sh does.
command -v nc >/dev/null || { echo "not available here: nc" >&2; exit 1; }
out=$(mktemp -d) || exit 1
trap 'kill $server 2>/dev/null; rm -r "$out"' EXIT
# Several of these scripts can run at once, so each takes a port of its own, and another one if somebody has it.
try=0
while :; do
  port=$((10000 + ($$ + try) % 7000 * 3)); "$1" 127.0.0.1:$port >"$out/log" 2>&1 & server=$!
  until grep -q ready "$out/log" || ! kill -0 $server 2>/dev/null; do sleep 0.1; done
  grep -q ready "$out/log" && break
  try=$((try + 1)); [ $try -lt 5 ] || { cat "$out/log"; exit 1; }
done
# Has the server ended a connection that its client still holds? /proc says so, where there is one.
hungup() { grep -qi ":$(printf %04X $port) 08 " /proc/net/tcp 2>/dev/null; }
# Client $1 sends its input, and stays until it has $2 lines. Its nc is ended here, since not every nc ends with its input.
client() (
  mkfifo "$out/in$1"; : >"$out/$1"; nc 127.0.0.1 $port <"$out/in$1" >"$out/$1" & nc=$!; exec 3>"$out/in$1"; cat >&3
  while [ "$(wc -l <"$out/$1")" -lt $2 ] && kill -0 $server 2>/dev/null && kill -0 $nc 2>/dev/null && ! hungup; do sleep 0.1; done
  kill $nc 2>/dev/null; wait $nc 2>/dev/null
)
i=0; while [ $i -lt 20000 ]; do echo "line $i of a long text"; i=$((i + 1)); done >"$out/long"
(echo one; sleep 2; echo two) | client a 2 &
a=$!
client b 20000 <"$out/long" &
b=$!
echo quick | client c 1
wait $a $b
echo last | client d 1   # when the others have left
[ "$(cat "$out/a")" = "one
two" ] && [ "$(cat "$out/c")$(cat "$out/d")" = quicklast ] && cmp "$out/long" "$out/b" && kill -0 $server || { echo "the server said:"; cat "$out/log"; exit 1; }
