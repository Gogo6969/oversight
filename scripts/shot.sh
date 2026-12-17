#!/bin/bash
# Screenshots for the README: opens the demo (made-up data) with launch arguments, saves each of its windows as
# PREFIX-1.png, PREFIX-2.png, ..., and quits that demo window again (by its process id; nothing else is touched).
#   scripts/shot.sh docs/shot -view day
set -euo pipefail
cd "$(dirname "$0")/.."
out="$1"; shift
pgrep -f "$PWD/build/Oversight.app/Contents/MacOS/Oversight" >/dev/null && { echo "a demo window is open: quit it first" >&2; exit 1; }
scripts/demo.sh "$@" >/dev/null
sleep 6
pid=$(pgrep -n -f "$PWD/build/Oversight.app/Contents/MacOS/Oversight")
swift -e "import CoreGraphics
let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in l where (w[\"kCGWindowOwnerPID\"] as? Int) == $pid && (w[\"kCGWindowLayer\"] as? Int) == 0 { print(w[\"kCGWindowNumber\"] as! Int) }" > "$out.windows"
n=0
while read -r wid; do n=$((n+1)); screencapture -x -o -l "$wid" "$out-$n.png"; echo "$out-$n.png"; done < "$out.windows"
rm -f "$out.windows"
kill "$pid"
