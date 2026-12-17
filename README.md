# Oversight

**One window for everything Claude has scheduled on your Mac.** Night tests, model benchmarks, big downloads, long
agent runs, cron jobs, launchd jobs and Claude scheduled tasks: what runs when, which jobs collide on the same
machine, what failed, was cancelled or gets repeated, and what came out of every run. Double-click any task and the
Claude thread that set it up opens, so you can change the task, its time or how often it repeats.

![Oversight: the list of every task, a conflict warning and a failed job in the side panel](docs/screenshot.png)

A native macOS app (SwiftUI, macOS 14+) with a shared calendar that Claude sessions write into, a command line
API so Claude can read the whole picture and save results, and no dependencies. Everything stays on your Mac.

- [Why](#why)
- [Features](#features): [day calendar](#day-calendar), [list and overlap warnings](#list-and-overlap-warnings),
  [search](#search), [results](#results), [result window](#large-result-window), [compare](#compare),
  [open in Claude](#open-in-claude)
- [Install](#install) and [try it with demo data](#try-it-with-demo-data)
- [Getting Claude to use it](#getting-claude-to-use-it)
- [Your machines: machines.json](#your-machines-machinesjson)
- [The calendar: night-schedule](#the-calendar-night-schedule)
- [The run log: track-run.sh](#the-run-log-track-runsh)
- [The API: oversight and HTTP](#the-api-oversight-and-http)
- [Privacy and safety](#privacy-and-safety)
- [Reference](#reference): launch arguments, environment variables, project layout

## Why

Claude Code sessions are good at setting up unattended work: "run the benchmark at 2 a.m.", "download the weights
tonight", "check the backups every morning". But every session plans on its own. One session restarts a machine
at 03:00 while another session's test is waiting to run on it; a job fails at night and nobody notices; a result
lives in a transcript you will never find again.

Oversight gives you, and every Claude session, the whole picture:

- **A shared calendar** (`night-schedule`) that Claude sessions check before they arm a job and register it in.
  It refuses a job that collides with another on the same machine.
- **One window** with every schedule on the Mac: that calendar, Claude's scheduled tasks, cron and launchd.
- **Overlap warnings** when two jobs need the same machine at the same time, or one restarts a machine another
  job uses.
- **What happened:** failed, partly done, cancelled, moved and repeated jobs, and jobs whose time is over with no
  result recorded.
- **Results** of every run and test, with their reports and numbers, and the numbers of speed tests side by side
  across runs.
- **A search** through all of it, old entries included, with filters for status and time.
- **A click opens Claude:** the thread that set the task up, where you change it by talking to Claude.

Oversight never changes a schedule itself. Every change goes through Claude. The one thing it writes is the
results that sessions save in it.

## Features

### Day calendar

One day with a column per machine, each row half an hour. A green bar means the slot is open on that machine, a
dark bar that it is taken. Machines are independent: a slot that is taken on the Mac Studio is still open on the
NAS. A job that uses two machines takes its slots on both.

![The day calendar, noon to noon: a column per machine, open and taken half hours, a conflict at 03:00](docs/screenshot-day.png)

- A calendar job takes every half hour it touches. Cron, launchd and Claude tasks have no known length, so they
  take the half hour they start in, on this Mac. Cancelled and moved jobs are drawn dashed and take nothing.
  Watchers that run many times a day are left out.
- **00–24 / 12–12:** midnight to midnight, or noon to noon, so a whole night is in one piece.
- ◀ Today ▶ (⌘← / ⌘→) change the day. Each column header says what is still open and shows the day as a strip.
- Which names belong to which machine comes from [machines.json](#your-machines-machinesjson).

### List and overlap warnings

Every task with a timeline (next 24 hours, last and next 24 hours, or a week), in groups: **Needs a look**
(failed, partly done, or over without a recorded result), **Running now**, **Coming up**, **Later**, **Finished or
cancelled** (last 7 days), **Background** (watchers that run many times a day), **Paused or switched off**.

The warnings at the top:

| Warning | When |
| --- | --- |
| **Conflict** (red) | two calendar jobs at the same time use the same machine or resource, or one restarts a machine the other uses. The same rule as `night-schedule check`. "Resolve in Claude" opens a session with both jobs written out |
| **Overlap** (orange) | two calendar jobs on the same machine at the same time that the calendar allows, for example both only use a shared model server |
| **Same time** (grey) | cron, launchd or Claude tasks that start within 5 minutes of each other |

Jobs on different machines never overlap. A failed job shows the job that repeats it ("Gets repeated as #8"), and
the repeat shows what it repeats.

### Search

The search field at the top (⌘F) searches everything Oversight knows: every task of all four sources, also
calendar entries closed long ago, cancelled or moved; every saved result with its report and numbers; and the
whole run log of cron and launchd jobs from its first run.

![Searching for "backup": coming up, done or failed, and every result, with the words marked](docs/screenshot-search.png)

- Every word must be found, in any field. Case and accents are ignored; `"two words"` in quotes stay together.
- Hits come in four groups: **Coming up and repeating** (next run first), **Done, failed or cancelled** (newest
  first), **Results of runs and tests** (newest first), and **Only mentioned in the text** (a word is only in a long
  text such as a report or a job's output; closed until you open it).
- The words are marked in each row. When they are in a field the row does not show, a line under it quotes that
  field ("NOTE …", "OUTPUT …").
- **Status** and **When** menus narrow it down: Failed, Failed or partly done, Successful, Never ran or no result
  recorded, Cancelled or moved, Planned, running or scheduled, Running now, Paused; the last 24 hours, 7 or 30 days,
  or the next 24 hours or 7 days. Each choice shows how many hits it keeps.

![The same search with Failed or partly done and Last 30 days](docs/screenshot-search-filters.png)

"Compare the numbers" and "Open in Results" carry the search words over to those views. Esc, the ✕ or a click on
another tab leaves the search.

### Results

What came out of every run and test, newest first, day by day. Three kinds:

| Kind | Where it comes from |
| --- | --- |
| **Saved by Claude** | a Claude session saved it with `oversight result add`: outcome, one line, a long report, numbers, files |
| **Calendar note** | the outcome and note of a calendar entry a session closed with `night-schedule done` |
| **Run log** | the exit code and last output of each cron or launchd run, if the job runs through [track-run.sh](#the-run-log-track-runsh). Jobs that run many times a day show only their failed runs |

![The results of runs and tests, with a speed test result in the side panel](docs/screenshot-results.png)

Filters: outcome, kind (**LLM and engine tests**: speed and quality tests of models and tests of inference
engines, marked by the session or recognised from the text), machine, time, session, latest result of each task,
where the result comes from, and a filter field. A right-click on a row shows the history of that task.

### Large result window

A double-click on a result (or ⌘O) opens it in a window of its own:

![A result in its own window: facts, numbers as a table, the Markdown report with its table](docs/screenshot-result-window.png)

- **Facts:** when it ran, how long, on which machine, which session and task.
- **Numbers** as one table when their names follow `<what was measured>_<measure>_<unit>`: `q4_mlx_first32k_s`,
  `q4_mlx_write_tok_s` and `q8_mlx_first32k_s` become rows `q4 mlx`, `q8 mlx` and columns `first32k (s)`,
  `write (tok/s)`.
- **Report:** the long text rendered as Markdown, tables included.
- **Files**, the other results of the same task, and **Copy as Markdown**.

### Compare

The numbers of speed tests from different runs side by side: one line per thing measured in one run, one column
per measure, with the change in percent from the run before. Green is better, red is worse (higher is better for
speeds, lower for times), and a star marks the best value of a column.

![Compare: the same four builds measured in two runs, with the change in percent](docs/screenshot-compare.png)

Group by thing measured or by run, take single runs out, or filter by name. Things are matched by the names the
sessions gave their numbers, so a session should keep the same name for the same build, model and engine version
from run to run.

### Open in Claude

A double-click on a task opens the Claude Code session that set it up, in the Claude desktop app. If that session
is gone or archived, Oversight opens a new one in the task's folder with the task written out, ready for you to say
what should change. A double-click on a result opens its large window; "Open in Claude" there goes back to the
session that saved it. [How the thread is found](docs/claude-setup.md#how-a-click-finds-the-right-claude-thread).

## Install

Needs macOS 14 (Sonoma) or later and Apple's Command Line Tools or Xcode (for Swift 5.9+ and `python3`).

```bash
git clone https://github.com/Gogo6969/oversight.git
cd oversight
scripts/build-app.sh --install
```

This builds `build/Oversight.app`, copies it to `/Applications`, and puts three command line tools in
`~/.claude/bin`:

| Tool | What it is |
| --- | --- |
| `night-schedule` | the shared calendar Claude sessions write into |
| `oversight` | the API: reads everything Oversight knows, saves results |
| `track-run.sh` | optional: wraps a cron or launchd job and logs how each run ended |

A tool that was already there with other content is kept as `<name>.bak-<date>`. `scripts/build-app.sh` without
`--install` only builds.

### Try it with demo data

```bash
scripts/demo.sh
```

Opens Oversight on a made-up home folder (`build/demo-home`): four machines, a calendar with a conflict, failed,
cancelled and moved jobs, cron and launchd jobs, Claude scheduled tasks, five weeks of run log and saved speed test
results. All screenshots here come from it. It reads and writes nothing outside `build/demo-home`, and it runs
next to your own Oversight.

## Getting Claude to use it

Oversight shows what Claude sessions have scheduled, but only if the sessions tell it. Three steps:

1. **Install** (above): the tools land in `~/.claude/bin`.
2. **Add the rules to `~/.claude/CLAUDE.md`.** Claude Code reads that file at the start of every session, so every
   session will check the calendar before arming a job, register it, close it with the true outcome, save its
   results, and look into Oversight when you ask. The block to paste is in
   **[docs/claude-setup.md](docs/claude-setup.md)**.
3. **Name your machines** in `~/.claude/oversight/machines.json` (optional, [below](#your-machines-machinesjson)).

Then talk to Claude as usual:

| You say | Claude runs |
| --- | --- |
| "Run the speed test tonight at 2, it takes about an hour" | `night-schedule check`, arms the job, `night-schedule add`; on a conflict it tells you and suggests another time |
| "Look into Oversight" / "What runs tonight?" | `oversight summary`, `oversight day tomorrow --noon` |
| "Is the studio free tomorrow night?" | `oversight day tomorrow --for studio` |
| "Did the backup fail this week?" | `oversight search backup --status failed --days 7` |
| "How did the last speed tests compare?" | `oversight compare` |
| (after a test has run) | `night-schedule done <id> --outcome ok`, then `oversight result add ... --number q4_mlx_write_tok_s=52` |

## Your machines: machines.json

Oversight and `night-schedule` read the same file, `~/.claude/oversight/machines.json`. Without it there is one
machine, this Mac. An example (also in [docs/machines.example.json](docs/machines.example.json)):

```json
{
  "this_mac": "mini",
  "machines": [
    {"id": "studio", "title": "Mac Studio", "hint": "local LLM server"},
    {"id": "nas", "title": "NAS"},
    {"id": "mini", "title": "Mac mini", "hint": "cron, launchd, Claude tasks"}
  ],
  "runs_on": {"llm": ["studio"], "studio-models": ["studio"], "chat-app": ["mini", "studio"]},
  "shared": ["llm"],
  "model_resources": ["studio-models"]
}
```

| Key | Meaning |
| --- | --- |
| `this_mac` | the name of the Mac Oversight runs on. Every cron, launchd and Claude scheduled task runs here |
| `machines` | the machines that always get a column in the day calendar, in this order (`this_mac` comes last). `title` and `hint` are shown in the column header |
| `runs_on` | names a job may give in `--uses` that mean other machines: `llm` (a model server) is on the studio; `chat-app` has its host on the mini and its model on the studio, so a chat-app test is on both |
| `shared` | names many jobs may use at the same time without a conflict, such as a model server that answers many callers. Two jobs that share one only *overlap* (orange); restarting its machine still *conflicts* |
| `model_resources` | names that mean "stops or loads models": a job that uses one counts as an LLM test in the Results filter |
| `engine_words`, `not_a_test` | extra words for recognising tests of inference engines, and words that mark something as no test |

Oversight reads the file when it starts: quit and reopen it after a change.

## The calendar: night-schedule

A small Python tool (standard library only) over a SQLite file, `~/.claude/night-schedule/schedule.db`.

| Command | What it does |
| --- | --- |
| `night-schedule check --start "2026-12-01 03:00" --end "2026-12-01 03:50" --uses studio,llm [--restarts studio]` | exit 0 when free; exit 1 and the conflicts when another job uses the same machine or resource in that time, or a restart hits a machine another job uses |
| `night-schedule add --session NAME --what "one line" --start ... --end ... --uses ... [--restarts ...] [--repeat daily\|weekdays\|weekly\|monthly] [--where PATH] [--retry-of ID]` | registers a job and prints its id; refuses on a conflict (`--force` only with your OK). Records the Claude session and folder it runs in |
| `night-schedule update ID [--start] [--end] [--what] [--uses] [--restarts] [--repeat ...\|none] [--where]` | changes a planned job; checks conflicts again |
| `night-schedule list [--all]` | upcoming and running jobs (`--all`: also finished and removed ones) |
| `night-schedule show ID` | every field of one job |
| `night-schedule done ID --outcome ok\|partial\|failed [--note "how it went"]` | closes a job with its outcome |
| `night-schedule remove ID [--moved] [--note "why"]` | cancelled; `--moved` when it runs at another time |

Two jobs conflict when they share a name in `--uses` (except `shared` names) or when one `--restarts` a machine the
other uses in any way, also through `runs_on`. Times are local, `YYYY-MM-DD HH:MM`. A job that repeats is one
entry; a job that runs again after a failure points to the old one with `--retry-of`, and Oversight shows the link
both ways.

## The run log: track-run.sh

Optional. Put `track-run.sh NAME` in front of a cron or launchd command and every run is logged with its exit code
and the last 4000 characters of its output. Oversight shows the runs in Results and in the search, and marks the
failed ones.

```
0 3 * * * $HOME/.claude/bin/track-run.sh photo-backup /Users/you/scripts/photo-backup.sh
```

The job's output still goes where it went before. The log is a SQLite file, `~/.claude/oversight/runs.db` (the
`DB=` line in the script; Oversight reads it from the script your crontab line or launchd job names).

## The API: oversight and HTTP

Everything the window shows, as JSON, for Claude sessions and scripts. Reading changes nothing, and the API never
changes a schedule. The one thing it writes is a result.

| Door | When it works |
| --- | --- |
| `~/.claude/bin/oversight <command>` | always, also with the window closed |
| `http://127.0.0.1:47600/<command>?option=value` | while the app is open; this Mac only. GET reads, POST with a JSON body saves a result |

| Command | Answer |
| --- | --- |
| `summary` | running now, needs a look, the next 24 hours, how the last 24 hours went, overlap counts |
| `search WORDS [--status failed\|problems\|partly_done\|ok\|no_result\|cancelled\|active\|running\|paused] [--days N \| --next N] [--in all\|tasks\|results] [--limit 100]` | everything that holds the words, as in the window: `tasks`, `past_tasks`, `results`, `only_mentioned`, each hit with its `state` and, when the words are not in its title, `found_in` and `text_around`. HTTP: `/search?q=backup&status=failed&days=7` |
| `tasks [--source calendar\|claude_task\|cron\|launchd] [--state active\|needs_look\|finished\|paused\|background\|all] [--q TEXT]` | the tasks, each with its last result |
| `task ID` (`db:60` or `60`, `cron:…`, `launchd:…`, `claude:…`) | one task in full: its next runs, overlaps, results and Claude thread |
| `overlaps [--days 7] [--level conflict\|overlap\|same_time]` | overlapping tasks |
| `day [today\|tomorrow\|YYYY-MM-DD] [--for MACHINE \| --for everything] [--noon] [--days N] [--tasks no]` | for each machine the open and taken half hours of a day and the tasks in them |
| `results [--days 14] [--task ID] [--outcome ok\|partial\|failed] [--from saved\|calendar\|run_log] [--kind model-test] [--for MACHINE] [--session NAME] [--latest] [--q TEXT] [--limit 100]` | results of runs, newest first |
| `result ID` (`12`, `calendar:66`, `run:1743`) | one result in full, with its long text |
| `compare [--kind model-test\|all] [--task ID] [--q TEXT] [--days 366]` | the numbers of speed tests across runs, with the change in percent from the run before |
| `result add --task ID --outcome ok\|partial\|failed --summary "one line" [--details TEXT \| --details-file PATH \| --details -] [--number name=value ...] [--file PATH ...] [--start ... --end ...] [--machine NAME] [--kind model-test] [--title ...]` | saves a result and prints it with its number. Without `--task`, give `--title` |
| `result update ID ...` / `result remove ID [--note why]` | changes a saved result / takes it out of the lists (it stays in the store, marked) |
| `help` | the full text, with every option |

Saving over HTTP: `POST /result/add` (also `/result/update`, `/result/remove`) with `Content-Type:
application/json` and the same names, for example
`{"task": "db:66", "outcome": "ok", "summary": "...", "numbers": {"q4_mlx_write_tok_s": 52}, "files": ["/path/log"]}`.
An open window shows a new result at once. `--compact` prints JSON on one line.

**For readable results:** write the report in Markdown with tables, and name numbers
`<what was measured>_<measure>_<unit>`, unit last (`_s`, `_ms`, `_tok_s`, `_gb`, `_pct`). The result window then
shows them as one table, and Compare matches them across runs.

## Privacy and safety

- Everything stays on your Mac. Oversight makes no network requests; the HTTP API listens on `127.0.0.1` only.
- The API refuses requests from web pages (they carry an `Origin`), requests for another host name, bodies that
  are not JSON, and bodies over 1 MB.
- Oversight only reads the calendar, your crontab, `~/Library/LaunchAgents`, the Claude desktop app's scheduled
  tasks and session list, and the run log. The only file it writes is its results store,
  `~/.claude/oversight/results.db`. It never changes a schedule.
- `link-sessions.py` reads your Claude transcripts (`~/.claude/projects`) on your Mac to find which session set up
  which task, and writes only session ids and folders into the calendar file.

## Reference

### Where the data comes from

| Source | Read from |
| --- | --- |
| Claude calendar | `~/.claude/night-schedule/schedule.db`, written by `night-schedule` |
| Claude scheduled tasks | `~/Library/Application Support/Claude/scheduled-task-grants/*/*/scheduled-tasks.json` (the Claude desktop app) |
| cron | `crontab -l` (lines that start with `#PAUSED#` show as paused; the comment above a line is its description) |
| launchd | `~/Library/LaunchAgents/*.plist` with `StartCalendarInterval` or `StartInterval` |
| Saved results | `~/.claude/oversight/results.db` (Oversight's own store) |
| Run log | the database named in `track-run.sh` (`~/.claude/oversight/runs.db`) |
| Machines | `~/.claude/oversight/machines.json` |

### Environment variables

| Variable | What it does |
| --- | --- |
| `OVERSIGHT_HOME` | the home folder whose `~/.claude` and `~/Library` Oversight reads (the demo uses it) |
| `OVERSIGHT_CRONTAB` | a file read instead of `crontab -l` |
| `OVERSIGHT_RUN_LOG` | the run log database, instead of the one named in `track-run.sh` |
| `OVERSIGHT_MACHINES` | another machines file |
| `OVERSIGHT_RESULTS_DB` | another results store |
| `NIGHT_SCHEDULE_DB` | another calendar file (also for `night-schedule`) |
| `OVERSIGHT_PORT` | the port of the HTTP API (default 47600) |
| `OVERSIGHT_BIN` | the app binary the `oversight` command runs |
| `OVERSIGHT_BUNDLE_ID` | the bundle id `build-app.sh` gives the app |

### Launch arguments

`open -n /Applications/Oversight.app --args -view list -select db:5`

| Argument | What it does |
| --- | --- |
| `-view day\|list\|results\|compare` | the view to open with |
| `-select db:60`, `-select result:12` | select a task or result |
| `-search WORDS`, `-searchStatus failed`, `-searchWhen last7` | open with a search |
| `-span day\|two\|week`, `-collapse soon,later` | the list's time span, collapsed groups |
| `-day 1`, `-noon YES` | the day calendar: days from today, noon to noon |
| `-resultsFilter TEXT`, `-resultsKind model-test`, `-compareFilter TEXT` | filters |
| `-openResult 12` | open a result's large window |
| `-open db:60` | open that task in Claude right after launch |

### Keyboard

⌘F search · Esc leave the search · ⌘R refresh · ⌘O open the selected result in a large window · ⌘← / ⌘→ previous
or next day

### Project layout

```
Sources/Oversight/
  OversightApp.swift    app, menus, windows
  Store.swift           reads every source; the snapshot the window and the API answer from
  Model.swift           tasks, schedules, overlap rules
  Config.swift          paths and machines.json
  Views.swift           main window: list, side panel, warnings
  DayView.swift         day calendar
  SearchView.swift      search window; Search.swift: the search itself
  Results.swift         results store and run log; ResultsView.swift, ResultWindow.swift
  Compare.swift         compare view
  Api.swift             API (command line and HTTP); ApiResults.swift: saving results
  ClaudeLink.swift      opening tasks and results in Claude
tools/
  night-schedule        the shared calendar (Python, standard library)
  oversight             the API on the command line
  track-run.sh          run logger for cron and launchd jobs
  link-sessions.py      finds the Claude session behind each task
scripts/
  build-app.sh          build and install
  demo.sh               open Oversight on made-up data; make-demo.py writes it
  shot.sh               screenshots of the demo
docs/
  claude-setup.md       the rules for ~/.claude/CLAUDE.md, and how Claude uses Oversight
  machines.example.json
```

## License

[MIT](LICENSE)
