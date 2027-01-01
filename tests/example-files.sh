#!/bin/sh
# example-files.sh PROGRAM: examples/files ticks, reads back what it wrote, leaves no helper behind, and ends with an error if it cannot write.
command -v pgrep >/dev/null || { echo "not available here: pgrep" >&2; exit 1; }
out=$(mktemp -d) || exit 1
trap 'rm -r "$out"' EXIT
cp "$1" "$out/files" || exit 1   # so its helpers can be told from those of others
said=$("$out/files" "$out/notes.txt") || { echo "exit status $?: $said"; exit 1; }
echo "$said" | grep -qx tick && echo "$said" | grep -qx "read 9 bytes" && [ "$(cat "$out/notes.txt")" = "buy milk" ] || { echo "it prints: $said"; exit 1; }
said=$("$out/files" "$out/no-folder/notes.txt"); code=$?
[ $code = 1 ] && echo "$said" | grep -q "^$out/no-folder/notes.txt: " || { echo "no folder: exit status $code: $said"; exit 1; }
! pgrep -f "$out/" || { echo "a helper is left"; exit 1; }
