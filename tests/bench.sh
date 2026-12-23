#!/bin/sh
# "make bench": how long mit-scheme and mechanics take to start, and some
# book-style scmutils work (tests/bench.scm), with a plot drawn without
# showing its window.  Each is timed 3 times.  With a folder, times the
# programs in it instead of build's.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
bin=$(cd "${1:-$root/build}" && pwd)
work=$root/build/bench
rm -rf "$work"
mkdir -p "$work"
export MITSCHEME_GRAPHICS_HIDDEN=1
python3 - "$bin" <<'PY'
import statistics, subprocess, sys, time
for name in ["mit-scheme", "mechanics"]:
    command = [sys.argv[1] + "/" + name, "--no-init-file", "--eval", "(%exit 0)"]
    times = []
    for i in range(20):
        start = time.perf_counter()
        subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, check=True)
        times.append((time.perf_counter() - start) * 1000)
    print("%-38s %4.0f ms (median of 20)" % ("start " + name, statistics.median(times)))
PY
for i in 1 2 3; do
  (cd "$work" && "$bin/mechanics" "$root/tests/bench.scm")
done | grep '^BENCH ' | sort -s -k2,5 | sed 's/^BENCH //'
