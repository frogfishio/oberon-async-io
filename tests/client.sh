#!/bin/sh
# client.sh PROGRAM: the client gets its bytes back from a server that is slow, gives up on one that says nothing, and notices that there is none.
command -v nc >/dev/null || { echo "not available here: nc" >&2; exit 1; }
port=$((10000 + $$ % 7000 * 3))   # three ports of its own, since several of these scripts can run at once
(sleep 1; printf ABCDE; sleep 1) | nc -l 127.0.0.1 $port >/dev/null & sleep 0.5
said=$("$1" 127.0.0.1:$port); [ "$said" = "5 bytes are back" ] || { echo "slow server: $said"; exit 1; }
wait
sleep 5 | nc -l 127.0.0.1 $((port + 1)) >/dev/null & sleep 0.5
said=$("$1" 127.0.0.1:$((port + 1))); [ "$said" = "no answer within two seconds" ] || { echo "silent server: $said"; exit 1; }
said=$("$1" 127.0.0.1:$((port + 2))); [ "$said" = "the connection failed" ] || { echo "no server: $said"; exit 1; }
