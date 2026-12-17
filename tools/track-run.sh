#!/bin/bash
# track-run.sh NAME COMMAND [ARGS...]
# Runs a cron or launchd job and logs how it ended (exit code and the last 4000 characters of its output), so
# Oversight shows every run in Results and in the search, and marks the failed ones.
#
#   crontab:  0 3 * * * $HOME/.claude/bin/track-run.sh photo-backup /Users/you/scripts/photo-backup.sh
#   launchd:  <key>ProgramArguments</key> <array> <string>/Users/you/.claude/bin/track-run.sh</string>
#             <string>photo-index</string> <string>/Users/you/scripts/index.sh</string> </array>
#
# The job's output still goes where it went before (cron mail, the launchd log). Oversight finds this database by
# reading the DB= line below from the script the crontab line or launchd job names; keep the line as it is.
DB="$HOME/.claude/oversight/runs.db"

name="${1:?usage: track-run.sh NAME COMMAND [ARGS...]}"
shift
out=$(mktemp -t track-run)
"$@" 2>&1 | tee "$out"
code=${PIPESTATUS[0]}
mkdir -p "$(dirname "$DB")"
/usr/bin/python3 - "$DB" "$name" "$code" "$out" <<'PY' || echo "track-run.sh: could not log the run in $DB" >&2
import sqlite3, sys, time
db, name, code, path = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
tail = open(path, "rb").read()[-4000:].decode("utf-8", "replace")
c = sqlite3.connect(db, timeout=20)
c.execute("create table if not exists cron_history (id integer primary key autoincrement, job_id text not null,"
          " ran_at integer not null, exit_code integer not null, output_tail text)")
c.execute("create index if not exists idx_cron_history_job on cron_history(job_id, ran_at desc)")
c.execute("insert into cron_history (job_id, ran_at, exit_code, output_tail) values (?, ?, ?, ?)",
          (name, int(time.time()), code, tail))
c.commit()
PY
rm -f "$out"
exit "$code"
