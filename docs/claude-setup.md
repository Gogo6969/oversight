# Getting Claude to use Oversight

Oversight shows what Claude sessions have scheduled, but only if the sessions tell it. That takes three things:

1. **The tools** in `~/.claude/bin`: `night-schedule` (the shared calendar), `oversight` (reads everything and saves
   results) and, if you like, `track-run.sh` (logs every cron or launchd run). `scripts/build-app.sh --install`
   puts them there.
2. **A few rules in `~/.claude/CLAUDE.md`.** Claude Code reads this file at the start of every session, in every
   project, so every session follows them: check the calendar before arming a job, register it, close it with the
   true outcome, save the result, and look into Oversight when you ask.
3. **Your machine names** in `~/.claude/oversight/machines.json` (optional; see the README). Without it there is one
   machine, this Mac.

## The rules to paste

Copy this block into `~/.claude/CLAUDE.md` (create the file if it does not exist). Change the machine and resource
names in rule 4 to yours.

```markdown
# Night schedule and Oversight: rules for every session

Every unattended job a session arms, by night or by day (night tests, model trials, big downloads, long agent runs,
anything that restarts a machine or runs while I sleep or am away) goes into the shared calendar
`~/.claude/bin/night-schedule` (`--help` explains it). I watch this calendar in the Oversight app: what runs when,
overlaps, what failed, what was cancelled, what gets repeated. A click there opens the job in Claude, so what the
calendar says must be true.

1. BEFORE arming: `~/.claude/bin/night-schedule list`, then
   `~/.claude/bin/night-schedule check --start "YYYY-MM-DD HH:MM" --end "..." --uses <machines,resources> [--restarts <machine>]`.
   If it prints CONFLICT: pick another time or tell me. Never arm on top of another job.
2. Then register it: `night-schedule add --session <a short name for this session> --what "<one line>" --start ...
   --end ... --uses ... [--restarts ...] [--where <script or armed file>]`. Give the real latest end time, not the
   hoped-for one. A job that repeats: `--repeat daily|weekdays|weekly|monthly` (one entry, not one per run). A job
   that runs again because an earlier one failed, was cancelled or was moved: `--retry-of <old id>`.
3. When the job is over: `night-schedule done <id> --outcome ok|partial|failed --note "<result>"` (the true outcome:
   Oversight shows it). Cancelled: `night-schedule remove <id> --note "<why>"`; add `--moved` when it runs at another
   time. A planned job whose time, text or recurrence changes: `night-schedule update <id> --start ... --end ...
   [--repeat ...]` (it checks conflicts again); change the armed job itself too.
4. Names for --uses and --restarts: the machines `studio`, `nas`, `mini` (this Mac) and the resources `llm` (the
   model server on the studio, many jobs may use it at once) and `network` (large downloads). They are defined in
   ~/.claude/oversight/machines.json.
5. To look into Oversight (I say "look into Oversight" / "check Oversight", or you need the whole picture):
   `~/.claude/bin/oversight summary | tasks | task <id> | overlaps | day [today|tomorrow|YYYY-MM-DD] [--for <machine>] |
   results | result <id> | compare` (`oversight help` explains it). JSON, works with the app open or closed. It
   covers what `night-schedule list` does not: cron, launchd and Claude scheduled tasks, overlaps between all of
   them, each day's open and taken half-hour slots per machine, and the results of past runs. To find everything
   about one thing (a job, a model, a test), past and planned, the whole run log included:
   `oversight search <words> [--status failed|problems|ok|no_result|cancelled|active|running|paused] [--days N | --next N]`,
   for example `oversight search backup --status failed --days 7`. The word "failed" in the search words also
   finds texts that only mention a failure; `--status failed` goes by the recorded outcome. Reading changes
   nothing, and it does not replace rule 1.
6. Save the result of every run and test in Oversight, right after `night-schedule done` (the calendar note stays
   one line; the full result goes here): `~/.claude/bin/oversight result add --task <calendar id> --outcome
   ok|partial|failed --summary "<one line: what came out>" [--details-file <report> | --details "<text>"]
   [--number name=value ...] [--file <log or report> ...]`. Give what was measured as numbers, so runs can be
   compared. A test of an LLM (speed, quality) or of an inference engine also gets `--kind model-test`. Write the
   report in Markdown, with tables where there are rows to compare, and name each number
   `<what was measured>_<measure>_<unit>`, unit last (`_s`, `_ms`, `_tok_s`, `_gb`, `_pct`), for example
   `q4_mlx_first32k_s`, `q4_mlx_write_tok_s`. Keep the name the same for the same thing from run to run
   (`oversight compare` matches by it) and give a different thing a different name. A run that was not in the
   calendar: `--title "<what>"` instead of `--task`. A wrong result: `oversight result update <number> ...` or
   `oversight result remove <number> --note "<why>"`.
```

## What to say to Claude

Once the rules are in place you talk to Claude as usual. Some examples, and what a session then does:

| You say | Claude runs |
| --- | --- |
| "Run the speed test tonight at 2, it takes about an hour" | `night-schedule check`, then arms the job and `night-schedule add`. On a conflict it tells you and suggests another time |
| "Look into Oversight" / "What runs tonight?" | `oversight summary`, `oversight day tomorrow --noon` |
| "Is the studio free tomorrow night?" | `oversight day tomorrow --for studio` (open and taken half hours) |
| "Did the backup fail this week?" | `oversight search backup --status failed --days 7` |
| "How did the last speed tests compare?" | `oversight compare` |
| "Move the download to Saturday" | `night-schedule update <id> --start ... --end ...`, and changes the armed job too |
| (after a test) | `night-schedule done <id> --outcome ...`, then `oversight result add ...` with the numbers |

## How a click finds the right Claude thread

Double-clicking a task in Oversight opens the Claude Code session that set it up, in the Claude desktop app
(`claude://code/continue?session=…`), so you can change the task, its time or its recurrence right where it was
made.

- `night-schedule add` records the session it runs in (the `CLAUDE_CODE_HOST_SESSION_ID` the Claude desktop app
  sets) and its folder.
- For older entries and for cron, launchd and Claude scheduled tasks, `tools/link-sessions.py` looks through your
  Claude transcripts (`~/.claude/projects`) for the session that added the job or talks about it most. Oversight
  runs it in the background twice a day.
- When no session is found, or it was archived, Oversight opens a new Claude Code session in the task's folder with
  the task written out, ready for you to say what should change.

Results work the same way: `oversight result add` records the session that saved the result, and "Open in Claude"
on a result goes back to it.

## Checking that it works

```bash
~/.claude/bin/night-schedule list
~/.claude/bin/oversight summary
~/.claude/bin/oversight help
```

Then ask a Claude session to "look into Oversight". It should run `oversight summary` and tell you what runs next
and what needs a look.
