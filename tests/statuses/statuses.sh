#!/bin/sh
# statuses.sh PACKAGES GROUPS PART PARTS: what if a call in an example says something else than it should? Each line of faults.txt changes one place in an
# example. The changed program must fail so that whoever judges the example sees it, or, if the line ends with "passes", go on as if nothing had been.
# Run it in the folder of the library. PACKAGES holds oberon-stdlib, oberon-async and oberon-reactor. GROUPS is "child library files readme", which open no
# socket, or some of "turns ask client echo cores". Every PARTS-th line is run, from the PART-th on. `fits` in the place of GROUPS only looks whether each
# line fits and compiles. A line that hangs hangs this script: whoever runs it sets a limit, as bar.sh does.
packages=$1 groups=$2 part=${3:-1} parts=${4:-1} here=$(pwd -P)
work=$(mktemp -d) || exit 1; trap 'rm -r "$work"' EXIT

# Every line of code in README.md must be in an example, or in readme/Main.ob. Comments and spaces do not count.
plain() { sed -e 's/(\*[^*]*\*)//g' -e 's/[ ;]*$//' -e 's/^[ |]*//' -e '/^$/d' -e '/^\.\.\.$/d'; }
awk '/^```oberon$/ { on = 1; next } /^```$/ { on = 0 } on' README.md | plain | sed 's/^IMPORT.*//; /^$/d; /^VAR data/d' >"$work/readme"
cat examples/src/*.ob examples/*/src/*.ob tests/statuses/readme/*.ob | plain >"$work/code"
grep -vxFf "$work/code" "$work/readme" >"$work/only" && { echo "only in README.md:"; cat "$work/only"; exit 1; }

build() {   # build GROUP: the example in $work/main, with the library, as one project
  mkdir "$work/p" "$work/p/src" && cp -R "$packages/oberon-stdlib/src" "$work/p/src/stdlib" && cp -R "$packages/oberon-async/src" "$work/p/src/async" &&
    cp -R "$packages/oberon-reactor/src" "$work/p/src/reactor" && cp -R src "$work/p/src/lib" && mv "$work/main" "$work/p/src/main" || exit 1
  printf '[package]\nname = "x"\nversion = "1.0.0"\ndialect = "oberon/07z"\nencoding = "source/utf8"\nfiles = ["src/**"]\n' >"$work/p/gritpack.toml"
  oberon build "$work/p" --root-file src/main/Main.ob -q -o "$work/program" >"$work/said" 2>&1; built=$?; rm -r "$work/p"; return $built
}
folder() { case $1 in echo) echo examples/src ;; readme) echo tests/statuses/readme ;; *) echo "examples/$1/src" ;; esac; }
prints() { said=$("$work/program"); code=$?; [ $code = 0 ] && [ "$said" = "$1" ] || { echo "exit status $code, it prints: $said"; return 1; }; }
judge() {
  case $1 in
    child) prints "tick 1
tick 2
tick 3
the child ended with status 7" ;;
    library) prints "tick 1
tick 2
tick 3
the other process said 6 bytes, and nobody waits for more" ;;
    files) sh tests/example-files.sh "$work/program" ;;
    readme) echo "tea and milk" >"$work/notes.txt"; cd "$work" && prints "tea and milk

20 116 97
over"; ok=$?; cd "$here" && return $ok ;;
    turns) sh tests/turns.sh "$work/program" "$packages/oberon-async/README.md" ;;
    *) sh "tests/$1.sh" "$work/program" ;;
  esac
}

bad=0 n=0 ran=0
[ "$groups" = fits ] || for g in $groups; do   # as it is
  cp -R "$(folder $g)" "$work/main" && build $g && judge $g >"$work/said" 2>&1 || { echo "$g, unchanged:"; cat "$work/said"; bad=1; }
done
while IFS='|' read -r id group file old new sees; do
  case $id in '' | '#'*) continue ;; esac
  case " $groups " in *" $group "* | ' fits ') ;; *) continue ;; esac
  n=$((n + 1)); [ $((n % parts)) = $((part % parts)) ] || continue
  cp -R "$(folder "$group")" "$work/main" && [ -f "$work/main/$file" ] && [ -n "$sees" ] || { echo "$id: names no example or no file"; exit 1; }
  # <NL> is a line end, <AND> stands between two changes of one file. Each must fit once.
  OLD=$old NEW=$new awk 'BEGIN { RS = "\001"; n = split(ENVIRON["OLD"], o, "<AND>"); split(ENVIRON["NEW"], w, "<AND>") }
    { for (i = 1; i <= n; i++) { gsub("<NL>", "\n", o[i]); gsub("<NL>", "\n", w[i]); p = index($0, o[i]); if (!p || index(substr($0, p + 1), o[i])) exit 1
        $0 = substr($0, 1, p - 1) w[i] substr($0, p + length(o[i])) } printf "%s", $0 }' "$work/main/$file" >"$work/new" || { echo "$id: does not fit exactly once"; bad=1; rm -r "$work/main"; continue; }
  mv "$work/new" "$work/main/$file"
  build $group || { echo "$id: does not compile"; cat "$work/said"; bad=1; continue; }
  ran=$((ran + 1)); [ "$groups" != fits ] || continue
  if judge $group >"$work/said" 2>&1; then
    [ "$sees" = passes ] || { echo "$id: nobody sees it"; bad=1; }
  elif [ "$sees" = passes ]; then echo "$id: this should pass:"; cat "$work/said"; bad=1
  else grep -qF -- "$sees" "$work/said" || { echo "$id: seen, but not \"$sees\":"; cat "$work/said"; bad=1; }
  fi
done <tests/statuses/faults.txt
[ $ran -gt 0 ] || { echo "no line of faults.txt is for: $groups"; exit 1; }
[ $bad = 0 ] && echo "$ran changed programs, all as they should be"; exit $bad
