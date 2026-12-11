#!/bin/sh
# Compares Go's exec.LookPath with proc_find_program on a fixture, for an absolute and a relative PATH.
#   lookup_check.sh <golden_go_linux> <lookup_runner_linux> <fixture parent dir>
go="$1"; tigr="$2"; base="$3"
here="$(cd "$(dirname "$0")" && pwd)"
sh "$here/make_fixture.sh" "$base/fixture" || exit 1
fix="$base/fixture"
bad=0
for mode in abs rel; do
  if [ "$mode" = abs ]; then P="$fix/bin1:$fix/bin2:/usr/bin:/bin"; else P="bin1:bin2:/usr/bin"; fi
  (cd "$fix" && env -i PATH="$P" "$go" lookup "$fix" > "$base/go_$mode.txt"; env -i PATH="$P" "$tigr" "$fix" > "$base/tigr_$mode.txt")
  if diff "$base/go_$mode.txt" "$base/tigr_$mode.txt" > "$base/diff_$mode.txt"; then
    echo "lookup ($mode PATH): $(wc -l < "$base/go_$mode.txt") names identical to Go exec.LookPath"
  else
    echo "lookup ($mode PATH): DIFFERENT"; cat "$base/diff_$mode.txt"; bad=1
  fi
done
exit $bad
