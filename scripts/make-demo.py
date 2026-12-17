#!/usr/bin/python3
"""make-demo.py HOME_DIR - writes a made-up home folder for trying Oversight (and for its screenshots).

Everything in it is invented: a calendar with planned, running, failed, cancelled and moved jobs (and one conflict),
a crontab, two launchd jobs, three Claude scheduled tasks, a run log of five weeks and saved results of speed tests.
Times are relative to now, so the demo always looks current. scripts/demo.sh runs this and opens Oversight on it;
nothing outside HOME_DIR is read or written.
"""
import datetime as dt, json, os, plistlib, random, shutil, sqlite3, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FMT = "%Y-%m-%d %H:%M"
YOU = "/Users/you"                      # the made-up user whose paths the demo shows

home = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "build", "demo-home"))
if os.path.exists(home):
    if not os.path.exists(os.path.join(home, ".oversight-demo")):
        sys.exit(f"{home} exists and is no demo folder: give an empty or new folder")
    shutil.rmtree(home)
os.makedirs(home)
open(os.path.join(home, ".oversight-demo"), "w").write("made by scripts/make-demo.py\n")

now = dt.datetime.now().replace(second=0, microsecond=0)
today = now.replace(hour=0, minute=0)
random.seed(7)


def at(days, hh, mm=0):
    return (today + dt.timedelta(days=days)).replace(hour=hh, minute=mm)


def f(t):
    return t.strftime(FMT)


env = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE")}
env.update(OVERSIGHT_HOME=home, OVERSIGHT_PORT="47619")

# --- machines ---------------------------------------------------------------------------------------------------
os.makedirs(home + "/.claude/oversight")
json.dump({
    "this_mac": "mini",
    "machines": [
        {"id": "studio", "title": "Mac Studio", "hint": "local LLM server"},
        {"id": "gpu-box", "title": "GPU box", "hint": "engine trials"},
        {"id": "nas", "title": "NAS"},
        {"id": "mini", "title": "Mac mini", "hint": "cron, launchd, Claude tasks"},
    ],
    "runs_on": {"llm": ["studio"], "studio-models": ["studio"], "chat-app": ["mini", "studio"]},
    "shared": ["llm"],
    "model_resources": ["studio-models"],
}, open(home + "/.claude/oversight/machines.json", "w"), indent=2)

# --- the calendar (night-schedule) ------------------------------------------------------------------------------
subprocess.run([ROOT + "/tools/night-schedule", "list"], env=env, check=True, stdout=subprocess.DEVNULL)
db = sqlite3.connect(home + "/.claude/night-schedule/schedule.db")
last_sunday = (today.weekday() + 1) % 7 or 7          # days back to the last Sunday before today
jobs = [
    # (session, what, start, end, uses, restarts, repeat, place, status, outcome, note, closed, retry_of)
    ("notes-search", "Nightly embeddings refresh for the notes search", at(-20, 0, 30), at(-20, 1, 30), "llm", "",
     "daily", YOU + "/Developer/notes-search/refresh.sh", "planned", "", "", "", None),
    ("llm-server", "Morning model health check: one test prompt per model, alert on errors", at(-30, 6), at(-30, 6, 15), "llm", "",
     "daily", YOU + "/Developer/llm-server/health.sh", "planned", "", "", "", None),
    ("home-backup", "Photo library backup to the NAS (rsync with checksums)", at(-last_sunday, 2), at(-last_sunday, 4),
     "nas,network", "", "weekly", YOU + "/scripts/photo-backup.sh", "planned", "", "", "", None),
    ("model-bench", "Download model-b-70b in 4-bit (40 GB) to the Mac Studio, sha256 checked",
     now - dt.timedelta(minutes=70), now + dt.timedelta(minutes=110), "network,studio", "", "",
     YOU + "/Developer/model-bench/fetch.sh", "planned", "", "", "", None),
    ("model-bench", "model-a-32b speed test: q4 and q8 on llama.cpp and MLX (first token on a 32K prompt, writing speed)",
     at(1, 2), at(1, 3, 30), "llm,studio,studio-models", "", "", YOU + "/Developer/model-bench/run-night.sh",
     "planned", "", "", "", None),
    ("studio-maintenance", "Restart the Mac Studio after the macOS update", at(1, 3), at(1, 3, 30), "studio", "studio", "",
     YOU + "/scripts/studio-update.sh", "planned", "", "", "", None),
    ("chat-app", "Chat app end-to-end test: 4 users, host on the mini, model on the studio", at(1, 22), at(1, 23, 30),
     "chat-app", "", "", YOU + "/Developer/chat-app/e2e.sh", "planned", "", "", "", 13),
    ("model-bench", "llama.cpp engine trial, second try: the new build against the current one, 3 rounds", at(2, 1), at(2, 5),
     "gpu-box", "", "", YOU + "/Developer/model-bench/engine-trial.sh", "planned", "", "", "", 10),
    ("photos", "Re-index the photo library (faces, places)", at(3, 23), at(3, 23, 45), "nas", "", "",
     YOU + "/scripts/photo-index.sh --full", "planned", "", "", "", None),
    ("model-bench", "llama.cpp engine trial: the new build against the current one, 3 rounds", at(-3, 1), at(-3, 3), "gpu-box", "",
     "", YOU + "/Developer/model-bench/engine-trial.sh", "done", "failed",
     "The new build crashed while loading the model (exit 134); the current build stays", f(at(-3, 1, 40)), None),
    ("model-bench", "model-a-32b speed test: q4 and q8 on llama.cpp and MLX", at(-2, 2), at(-2, 3, 20),
     "llm,studio,studio-models", "", "", YOU + "/Developer/model-bench/run-night.sh", "done", "ok",
     "q4 on MLX fastest: 15.2 s first token on 32K, 52 tok/s writing", f(at(-2, 3, 12)), None),
    ("model-bench", "model-a-32b speed test: q4 and q8 on llama.cpp and MLX", at(-9, 2), at(-9, 3, 20),
     "llm,studio,studio-models", "", "", YOU + "/Developer/model-bench/run-night.sh", "done", "ok",
     "first full run: 4 builds measured", f(at(-9, 3, 15)), None),
    ("chat-app", "Chat app load test with 4 users", at(-1, 23), at(-1, 23, 40), "chat-app", "", "",
     YOU + "/Developer/chat-app/e2e.sh", "removed", "moved", "moved to tomorrow 22:00: the studio was busy", f(at(-1, 18)), None),
    ("model-bench", "Benchmark of the vision model", at(-4, 4), at(-4, 5), "studio,studio-models", "", "",
     YOU + "/Developer/model-bench/vision.sh", "removed", "cancelled", "not needed: the model was withdrawn", f(at(-5, 16)), None),
    ("nas-move", "Move the backup script to the new NAS share", at(-2, 21), at(-2, 22), "nas", "", "",
     YOU + "/scripts/photo-backup.sh", "planned", "", "", "", None),
    ("home-backup", "Full photo library backup, first run on the new NAS", at(-6, 1), at(-6, 5, 30), "nas,network", "", "",
     YOU + "/scripts/photo-backup.sh --full", "done", "partial", "92% copied: the NAS went to sleep at 04:50", f(at(-6, 5, 2)), None),
]
for (session, what, s, e, uses, restarts, rep, place, status, outcome, note, closed, retry) in jobs:
    project = place.split("/Developer/")[1].split("/")[0] if "/Developer/" in place else "scripts"
    db.execute("insert into jobs (session, what, start, end, uses, restarts, daily, place, status, note, added, closed,"
               " repeat, session_id, cwd, outcome, retry_of) values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
               (session, what, f(s), f(e), uses, restarts, int(rep == "daily"), place, status, note,
                f(min(s, now) - dt.timedelta(days=1)), closed, rep, "", f"{YOU}/Developer/{project}", outcome, retry))
db.commit()

# --- crontab, track-run.sh and its run log ----------------------------------------------------------------------
open(home + "/crontab", "w").write("""SHELL=/bin/bash
# Morning digest: weather, calendar and unread mail in one note
0 7 * * * $HOME/.claude/bin/track-run.sh morning-digest /Users/you/scripts/morning-digest.sh
# Watch the inbox for invoices and file them
*/15 * * * * $HOME/.claude/bin/track-run.sh invoice-watch /Users/you/scripts/invoice-watch.py
# Weekly cleanup of caches and old logs
30 3 * * 0 $HOME/.claude/bin/track-run.sh disk-cleanup /Users/you/scripts/disk-cleanup.sh
# Check last night's backups and report problems
0 8 * * * $HOME/.claude/bin/track-run.sh backup-check /Users/you/scripts/backup-check.sh
# Weekly report of what ran and what failed
#PAUSED# 0 9 * * 1 $HOME/.claude/bin/track-run.sh weekly-report /Users/you/scripts/weekly-report.sh
""")
os.makedirs(home + "/.claude/bin")
shutil.copy(ROOT + "/tools/track-run.sh", home + "/.claude/bin/track-run.sh")

runs = sqlite3.connect(home + "/.claude/oversight/runs.db")
runs.execute("create table cron_history (id integer primary key autoincrement, job_id text not null, ran_at integer not null,"
             " exit_code integer not null, output_tail text)")
log = []
for d in range(-35, 1):
    day = today + dt.timedelta(days=d)
    if day.replace(hour=7, minute=1) < now:
        bad = d in (-12, -4)
        log.append(("morning-digest", day.replace(hour=7, minute=1), 1 if bad else 0,
                    "Error: calendar API timed out after 30 s" if bad else
                    f"Digest written: {random.randint(1, 5)} events, {random.randint(0, 30)} unread mails"))
    if day.replace(hour=8, minute=0) < now:
        bad = d == -6
        log.append(("backup-check", day.replace(hour=8, minute=0, second=20), 1 if bad else 0,
                    "Backup incomplete: 92% of the photo library copied, the NAS went to sleep" if bad else
                    f"Last night's backups are fine: {random.randint(900, 1500)} files changed, 0 errors"))
    if day.replace(hour=4, minute=31) < now:
        log.append(("photo-index", day.replace(hour=4, minute=31), 0, f"Indexed {random.randint(0, 60)} new photos"))
    if day.weekday() == 6 and day.replace(hour=3, minute=34) < now:
        log.append(("disk-cleanup", day.replace(hour=3, minute=34), 0, f"Freed {random.randint(12, 80) / 10} GB"))
    if day.weekday() == 0 and d < -20:
        log.append(("weekly-report", day.replace(hour=9, minute=2), 0, "Weekly report sent"))
t, k = now - dt.timedelta(days=2), 0
while t < now:
    bad = k == 70                                       # one failed run in two days
    k += 1
    log.append(("invoice-watch", t, 2 if bad else 0,
                "IMAP login failed: connection reset by peer" if bad else f"Checked mail: {random.choice([0, 0, 0, 1])} new invoices"))
    t += dt.timedelta(minutes=15)
for name, when, code, out in sorted(log, key=lambda x: x[1]):
    runs.execute("insert into cron_history (job_id, ran_at, exit_code, output_tail) values (?,?,?,?)",
                 (name, int(when.timestamp()), code, out))
runs.commit()

# --- launchd jobs -----------------------------------------------------------------------------------------------
os.makedirs(home + "/Library/LaunchAgents")
for label, args, when in [
    ("com.example.photo-index", [YOU + "/.claude/bin/track-run.sh", "photo-index", YOU + "/scripts/photo-index.sh"],
     {"StartCalendarInterval": {"Hour": 4, "Minute": 30}}),
    ("com.example.price-watch", [YOU + "/scripts/price-watch.py"], {"StartInterval": 3600}),
]:
    plistlib.dump({"Label": label, "ProgramArguments": args, **when}, open(f"{home}/Library/LaunchAgents/{label}.plist", "wb"))

# --- Claude scheduled tasks -------------------------------------------------------------------------------------
grants = home + "/Library/Application Support/Claude/scheduled-task-grants/demo/demo"
os.makedirs(grants)
iso = lambda t: t.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
json.dump({"scheduledTasks": [
    {"id": "daily-failure-review", "displayName": "Daily failure review", "cronExpression": "0 9 * * *", "enabled": True,
     "filePath": YOU + "/.claude/scheduled-tasks/daily-failure-review/SKILL.md", "cwd": YOU + "/Developer/ops",
     "lastRunAt": iso(at(0 if now.hour >= 9 else -1, 9))},
    {"id": "release-watch", "displayName": "Release watch: llama.cpp and MLX", "cronExpression": "0 12 * * *", "enabled": True,
     "filePath": YOU + "/.claude/scheduled-tasks/release-watch/SKILL.md", "cwd": YOU + "/Developer/model-bench",
     "lastRunAt": iso(at(0 if now.hour >= 12 else -1, 12))},
    {"id": "dependency-audit", "displayName": "Weekly dependency audit", "cronExpression": "0 10 * * 1", "enabled": False,
     "filePath": YOU + "/.claude/scheduled-tasks/dependency-audit/SKILL.md", "cwd": YOU + "/Developer/chat-app"},
]}, open(grants + "/scheduled-tasks.json", "w"), indent=2)

# --- saved results (through Oversight's own API, as a Claude session would save them) ---------------------------
app = os.environ.get("OVERSIGHT_BIN", ROOT + "/build/Oversight.app/Contents/MacOS/Oversight")


def save(*args, saved=None):
    out = subprocess.run([app, "--api", "result", "add", *args], env=env, cwd=home, capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit("saving a demo result failed: " + out.stdout + out.stderr)
    number = json.loads(out.stdout)["id"]
    if saved:
        r = sqlite3.connect(home + "/.claude/oversight/results.db")
        r.execute("update results set saved = ? where id = ?", (f(saved), number))
        r.commit()


def speed_report(rows, note):
    lines = ["## model-a-32b on the Mac Studio", "", "| Build | First token, 32K prompt | Writing |", "|---|---:|---:|"]
    lines += [f"| {b} | {s} s | {w} tok/s |" for b, s, w in rows]
    return "\n".join(lines + ["", note, "", "Prompt: 32,000 tokens of code; 3 rounds per build, the median is shown."])


for task, day, rows, summary in [
    ("db:12", -9, [("q4 · llama.cpp", 19.6, 39.8), ("q8 · llama.cpp", 26.1, 28.4), ("q4 · MLX", 16.4, 47.9), ("q8 · MLX", 22.7, 33.0)],
     "First full run: q4 on MLX fastest (16.4 s first token, 47.9 tok/s)"),
    ("db:11", -2, [("q4 · llama.cpp", 18.4, 41.2), ("q8 · llama.cpp", 24.9, 29.7), ("q4 · MLX", 15.2, 52.0), ("q8 · MLX", 21.8, 35.1)],
     "q4 on MLX still fastest and 9% faster at writing than last week (new MLX version)"),
]:
    nums = []
    for b, s, w in rows:
        key = "a32b_" + b.replace(" · ", "_").replace(".", "").lower()
        nums += ["--number", f"{key}_first32k_s={s}", "--number", f"{key}_write_tok_s={w}"]
    save("--task", task, "--outcome", "ok", "--kind", "model-test", "--summary", summary,
         "--details", speed_report(rows, "Same prompts and settings as every run."), *nums,
         "--start", f(at(day, 2, 1)), "--end", f(at(day, 3, 12)), "--machine", "studio", "--session", "model-bench",
         "--folder", YOU + "/Developer/model-bench", "--file", f"{YOU}/Developer/model-bench/logs/night-{f(at(day, 0))[:10]}.log",
         saved=at(day, 3, 14))
save("--task", "db:10", "--outcome", "failed", "--kind", "model-test",
     "--summary", "New llama.cpp build crashed while loading the model (exit 134); the current build stays",
     "--details", "## Engine trial\n\nThe new build stopped at load time in all 3 rounds:\n\n```\nload_tensors: allocating 18.2 GB\n"
                  "ggml_metal_init: error: out of memory\nAbort trap: 6 (exit 134)\n```\n\nThe current build answered normally "
                  "before and after the trial. Next try: with a smaller context.",
     "--start", f(at(-3, 1, 2)), "--end", f(at(-3, 1, 38)), "--machine", "gpu-box", "--session", "model-bench",
     "--folder", YOU + "/Developer/model-bench", "--file", YOU + "/Developer/model-bench/logs/engine-trial.log",
     saved=at(-3, 1, 40))
save("--task", "db:16", "--outcome", "partial", "--summary", "92% copied (1.1 of 1.2 TB): the NAS went to sleep at 04:50",
     "--number", "photo_backup_copied_tb=1.1", "--number", "photo_backup_files=184233", "--number", "photo_backup_hours=3.8",
     "--details", "Turn off the NAS sleep timer before the next full run; the weekly runs copy only the changes.",
     "--start", f(at(-6, 1)), "--end", f(at(-6, 4, 50)), "--machine", "nas", "--session", "home-backup",
     "--folder", YOU + "/scripts", saved=at(-6, 5, 2))
save("--title", "UPS battery check", "--outcome", "ok", "--summary", "Battery at 96%, runtime 41 minutes at the current load",
     "--number", "ups_battery_pct=96", "--number", "ups_runtime_min=41", "--start", f(at(-1, 15)), "--end", f(at(-1, 15, 20)),
     "--machine", "mini", "--session", "home-backup", "--folder", YOU + "/scripts", saved=at(-1, 15, 21))

print(home)
