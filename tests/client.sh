#!/bin/sh
# client.sh PROGRAM: the client gets its bytes back from a server that is slow, gives up on one that says nothing, and notices that there is none.
# On a busy computer its two seconds can pass before the server has answered. Then it is right to say so, and gets another try. A client that never gets
# its bytes back tries until somebody stops this script, as bar.sh does.
command -v nc >/dev/null || { echo "not available here: nc" >&2; exit 1; }
out=$(mktemp -d) || exit 1; trap 'kill $server $quiet 2>/dev/null; rm -r "$out"' EXIT
port=$((10000 + $$ % 7000 * 3))   # three ports of its own, since several of these scripts can run at once
program=$1
# Does nc listen at port $1? Linux tells, so the client starts when it does, and only once: nc takes one connection. Elsewhere the client tries until it can connect.
listens() { grep -qi ":$(printf %04X $1) 00000000:0000 0A" /proc/net/tcp 2>/dev/null; }
talk() {
  if [ -r /proc/net/tcp ]; then until listens $1; do kill -0 $2 2>/dev/null || { echo "nc does not listen"; exit 1; }; sleep 0.1; done; said=$("$program" 127.0.0.1:$1)
  else said="the connection failed"; while [ "$said" = "the connection failed" ]; do sleep 0.2; said=$("$program" 127.0.0.1:$1); done
  fi
}
while :; do
  (sleep 1; printf ABCDE; sleep 1) | nc -l 127.0.0.1 $port >"$out/got" & server=$!
  talk $port $server; [ "$said" = "no answer within two seconds" ] || break
  echo "slow server: $said, so once more"; wait
done
[ "$said" = "5 bytes are back" ] || { echo "slow server: $said"; exit 1; }
wait; [ "$(cat "$out/got")" = ABCDE ] || { echo "the server got: $(cat "$out/got")"; exit 1; }
mkfifo "$out/quiet"; nc -l 127.0.0.1 $((port + 1)) <"$out/quiet" >/dev/null & quiet=$!; exec 3>"$out/quiet"   # says nothing, and stays
talk $((port + 1)) $quiet; kill $quiet 2>/dev/null; [ "$said" = "no answer within two seconds" ] || { echo "silent server: $said"; exit 1; }
said=$("$1" 127.0.0.1:$((port + 2))); [ "$said" = "the connection failed" ] || { echo "no server: $said"; exit 1; }
