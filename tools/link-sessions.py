#!/usr/bin/python3
"""link-sessions - finds the Claude session (thread) behind every task Oversight shows, so a click opens that thread.

  * calendar jobs: the session whose transcript holds the `night-schedule add` answer "added #N: #N ..."
    -> written to jobs.session_id / jobs.cwd (only where they are empty)
  * routines (launchd jobs, cron jobs, Claude scheduled tasks): the session that talks about the routine most
    (its launchd label, its script file name, its task id) -> table routine_links(key, session_id, cwd, hits)

It only reads the transcripts (~/.claude/projects) and the Claude app's session list. Oversight runs it in the
background twice a day; run it by hand any time:  tools/link-sessions.py [-v]
"""
import collections, glob, json, os, plistlib, re, sqlite3, subprocess, sys

HOME = os.path.expanduser(os.environ.get("OVERSIGHT_HOME") or "~")      # OVERSIGHT_HOME: demo data or a copy
DB = os.environ.get("NIGHT_SCHEDULE_DB", HOME + "/.claude/night-schedule/schedule.db")
PROJECTS = HOME + "/.claude/projects"
APP = HOME + "/Library/Application Support/Claude"
VERBOSE = "-v" in sys.argv


def sessions():
    """cli session id -> the desktop app's session record"""
    out = {}
    for f in glob.glob(APP + "/claude-code-sessions/*/*/local_*.json"):
        try:
            d = json.load(open(f))
        except Exception:
            continue
        if d.get("cliSessionId") and d.get("sessionId"):
            out[d["cliSessionId"]] = d
    return out


def cli_id(path):
    """the session a transcript file belongs to (a subagent's transcript belongs to its parent)"""
    parts = path.split(os.sep)
    if "subagents" in parts:
        return parts[parts.index("subagents") - 1]
    return os.path.basename(path)[:-len(".jsonl")]


def rg_binary():
    for p in glob.glob(APP + "/claude-code-fixed/*/claude.app/Contents/MacOS/claude") + [HOME + "/.local/bin/claude"]:
        if os.access(p, os.X_OK):
            return p, True          # Claude Code's binary acts as ripgrep when argv[0] is "rg"
    for p in ("/opt/homebrew/bin/rg", "/usr/local/bin/rg"):
        if os.access(p, os.X_OK):
            return p, False
    return None, False


def search(patterns, fixed):
    """[(transcript path, matched text)] for every match of the patterns in the transcripts"""
    binary, _ = rg_binary()
    if binary:
        args = ["rg", "-o", "--no-heading", "--no-line-number", "-g", "*.jsonl"] + (["-F"] if fixed else [])
        for p in patterns:
            args += ["-e", p]
        r = subprocess.run(args + [PROJECTS], executable=binary, capture_output=True, text=True, errors="replace")
        hits = []
        for line in r.stdout.splitlines():
            i = line.find(".jsonl:")
            if i > 0:
                hits.append((line[:i + 6], line[i + 7:]))
        return hits
    rx = re.compile(("|".join(re.escape(p) for p in patterns) if fixed else "|".join(patterns)).encode())
    hits = []
    for f in glob.glob(PROJECTS + "/**/*.jsonl", recursive=True):
        try:
            data = open(f, "rb").read()
        except OSError:
            continue
        hits += [(f, m.decode("utf8", "replace")) for m in rx.findall(data)]
    return hits


def routine_keys():
    keys = set()
    for f in glob.glob(HOME + "/Library/LaunchAgents/*.plist"):
        try:
            d = plistlib.load(open(f, "rb"))
        except Exception:
            continue
        if "StartCalendarInterval" in d or "StartInterval" in d:
            keys.add(d.get("Label") or os.path.basename(f)[:-6])
    try:
        if os.environ.get("OVERSIGHT_CRONTAB"):                              # a file instead of `crontab -l`
            cron = open(os.path.expanduser(os.environ["OVERSIGHT_CRONTAB"])).read()
        else:
            cron = subprocess.run(["/usr/bin/crontab", "-l"], capture_output=True, text=True).stdout
    except OSError:
        cron = ""
    for line in cron.splitlines():
        line = line.replace("#PAUSED#", "").strip()
        if line.startswith("#"):
            continue
        for tok in line.split()[5:]:
            if tok.startswith("/") and re.search(r"\.(mjs|js|sh|py|ts)$", tok) and not tok.endswith("track-run.sh"):
                keys.add(os.path.basename(tok))
                break
    for f in glob.glob(APP + "/scheduled-task-grants/*/*/scheduled-tasks.json"):
        try:
            for t in json.load(open(f)).get("scheduledTasks", []):
                keys.add(t["id"])
        except Exception:
            continue
    return {k for k in keys if len(k) >= 8}


def main():
    sess = sessions()
    c = sqlite3.connect(DB, timeout=20)
    c.execute("create table if not exists routine_links (key text primary key, session_id text not null, cwd text not null"
              " default '', hits integer not null default 0)")
    have = {r[1] for r in c.execute("pragma table_info(jobs)")}
    if "session_id" not in have:
        sys.exit("run ~/.claude/bin/night-schedule list once first (it adds the session columns)")

    def best(cands):
        """cands: {cli id: weight}; the live session with the most weight (the oldest one on a tie)"""
        ranked = sorted(((w, -(sess[k].get("createdAt") or 0), k) for k, w in cands.items()
                         if k in sess and not sess[k].get("isArchived")), reverse=True)
        return sess[ranked[0][2]] if ranked else None

    # calendar jobs
    by_job = collections.defaultdict(dict)
    for path, text in search([r"added #[0-9]+: #[0-9]+ "], fixed=False):
        m = re.match(r"added #(\d+): #(\d+) ", text)
        if m and m.group(1) == m.group(2):
            by_job[int(m.group(1))][cli_id(path)] = 1
    linked = 0
    for jid, sid in c.execute("select id, session_id from jobs").fetchall():
        if sid or jid not in by_job:
            continue
        s = best(by_job[jid])
        if s:
            c.execute("update jobs set session_id = ?, cwd = case when cwd = '' then ? else cwd end where id = ?",
                      (s["sessionId"], s.get("cwd") or "", jid))
            linked += 1
            if VERBOSE:
                print(f"job #{jid} -> {s['sessionId']} ({s.get('title')})")

    # routines. Sessions of the Oversight project itself only list the routines; they never own one.
    surveys = {k for k, d in sess.items() if os.path.basename((d.get("cwd") or "").rstrip("/")) == "Oversight"}
    keys = sorted(routine_keys())
    count = collections.defaultdict(lambda: collections.defaultdict(int))
    if keys:
        for path, text in search(keys, fixed=True):
            if cli_id(path) not in surveys:
                count[text][cli_id(path)] += 1
        # the session that created a Claude scheduled task wins outright
        for path, text in search([r'create_scheduled_task.{0,80}"taskId\\?":\s*\\?"[A-Za-z0-9_-]+'], fixed=False):
            k = re.split(r'"', text.replace("\\", ""))[-1]
            if k in keys and cli_id(path) not in surveys:
                count[k][cli_id(path)] += 1000
    c.execute("delete from routine_links")
    routines = 0
    for k in keys:
        s = best({cli: n for cli, n in count.get(k, {}).items() if n >= 3})
        if not s:
            continue
        c.execute("insert or replace into routine_links (key, session_id, cwd, hits) values (?,?,?,?)",
                  (k, s["sessionId"], s.get("cwd") or "", count[k][s["cliSessionId"]]))
        routines += 1
        if VERBOSE:
            print(f"{k} -> {s['sessionId']} ({s.get('title')}, {count[k][s['cliSessionId']]} mentions)")
    c.commit()
    print(f"linked {linked} calendar job(s) and {routines} of {len(keys)} routine(s) to their Claude sessions")


if __name__ == "__main__":
    main()
