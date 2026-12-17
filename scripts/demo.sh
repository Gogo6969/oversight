#!/bin/bash
# Opens Oversight on made-up data, next to your own Oversight if that is open.
# Reads and writes nothing outside build/demo-home (made fresh each time by scripts/make-demo.py).
#   scripts/demo.sh                  the demo window
#   scripts/demo.sh -view day        launch arguments are passed on (see the README)
set -euo pipefail
cd "$(dirname "$0")/.."
[ -x build/Oversight.app/Contents/MacOS/Oversight ] || scripts/build-app.sh
home="$PWD/build/demo-home"
scripts/make-demo.py "$home" >/dev/null
open -n build/Oversight.app --env OVERSIGHT_HOME="$home" --env OVERSIGHT_CRONTAB="$home/crontab" \
  --env OVERSIGHT_PORT=47619 --args "$@"
echo "Oversight is open on demo data in $home"
echo "Its API:  OVERSIGHT_HOME=$home OVERSIGHT_CRONTAB=$home/crontab build/Oversight.app/Contents/MacOS/Oversight --api summary"
echo "      or  curl http://127.0.0.1:47619/summary"
