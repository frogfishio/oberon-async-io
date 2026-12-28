#!/bin/sh
# turns.sh PROGRAM README: examples/turns is the first program of the README of @oberon/async, and PROGRAM, which was built from it, prints what it should.
[ -f "$2" ] || { echo "there is no README of @oberon/async: $2"; exit 1; }
awk '/^```oberon$/ && !n { n = 1; on = 1; next } /^```$/ { on = 0 } on' "$2" | cmp - examples/turns/src/Main.ob || exit 1
said=$("$1") || { echo "exit status $?"; exit 1; }
[ "$said" = "what is the answer?
let me think
it is 7" ] || { echo "it prints: $said"; exit 1; }
