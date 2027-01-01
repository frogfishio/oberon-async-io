#!/bin/sh
# ask.sh PROGRAM: examples/ask gets no answer to its first question, asks until it has one, and ends without an error. On a busy computer it may ask more often.
said=$("$1") || { echo "exit status $?: $said"; exit 1; }
printf '%s\n' "$said" | tr '\n' ',' | grep -Eq '^(I ask,no answer,)+I ask,an answer of 5 bytes,$' || { echo "it prints: $said"; exit 1; }
