# Quibbit command line

`quibbit-bridge` is the command behind the bar widget: it owns the store, syncs
with the phone and fires reminders. The interface calls the same commands, so
anything it can do can be scripted. This page lists every command with its
options; the [user guide](GUIDE.md) covers daily use in the popup and the full
screen.

Every command takes `--json` (before or after the words) and explains its own
options with `--help`:

```bash
quibbit-bridge status --json
quibbit-bridge tasks add --help
```

Commands are listed by group: [notes](#notes), [tasks](#tasks),
[habits](#habits), [goals](#goals), [media](#media), [peers and sync](#peers-and-sync),
[backups](#backup), [setup](#setup) and [staging](#staging-for-the-interface).

## Conventions

- **Ids** — notes, tasks and goals use twelve hex characters (`9ea6a347180e`);
  habits use a number from 5000 up. Every `list` prints them.
- **Reminder phrases** — any option that takes a time (`--due`, `--reminder`,
  `--deadline`, `--repeat-until`, `when`) reads `2026-12-25 09:00`,
  `tomorrow 9am`, `in 2h`, `6pm`, `next monday 10am`, `kal 6 baje`, `har roz`
  and the like. `quibbit-bridge when "…"` previews how a phrase is understood
  before you use it.
- **Task titles** may carry their own date, time and priority: `@today`,
  `@tomorrow`, `@mon`, `@18:30`, `@2026-12-01` and `p1`–`p4`. What it
  understands is taken out of the title.
- **Errors** — a command that refuses (an id that does not exist, a time it
  cannot read, a habit still waiting on sub-tasks) prints
  `{"ok": false, "error": "…"}` with `--json` and exits 1; a time it cannot read
  is reported on standard error as well.
- **Where things live** — notes, tasks, habits, goals and backups are JSON files
  in `~/.local/share/quibbit-bridge/`, media in `…/media/`, settings in
  `~/.config/quibbit-bridge/config.json` (the keys are listed in the README).

## Notes

**`notes list [--search TEXT] [--category NAME] [--include-private]`**
List notes, pinned first and then by last change. `--search` matches the title
and the body, `--category` keeps one category, and `--include-private` adds the
notes marked private (they are left out otherwise).

**`notes add TEXT [--title T] [--category C] [--color #rrggbb] [--color-value N] [--pinned] [--private]`**
Create a note whose body is `TEXT` in Markdown. The title defaults to the first
line of the body, or *Untitled*. `--color` and `--color-value` are two ways to
give the same colour: the app stores it as an ARGB number (`0xFF4F46E5`).

**`notes save ID [--title T] [--content TEXT] [--color C] [--color-value N] [--category C] [--pinned true|false] [--private true|false]`**
Change the fields you pass; anything left out keeps its value. `--pinned` and
`--private` take `true` or `false`.

**`notes pin ID [on|off]`**, **`notes private ID [on|off]`**
Pin or unpin a note, mark it private or public. Without `on` or `off` they
toggle.

**`notes rm ID`**
Delete a note. A tombstone makes the phone delete its copy at the next sync.

```bash
quibbit-bridge notes add "- [ ] Buy milk" --title "Errands" --category Personal
quibbit-bridge notes list --search milk --json
```

## Tasks

**`tasks list [--filter all|today|upcoming|overdue|done] [--search TEXT] [--tag NAME] [--goal ID]`**
List tasks. `all` (the default) lists open tasks, `today` those due today or
overdue, `upcoming` those with a date, `overdue` and `done` the obvious ones.
Sorted by priority (1 first), then reminder time. `--search` matches title,
description, contact and categories; `--tag` keeps one category; `--goal` keeps
tasks linked to a goal.

**`tasks add TEXT [options]`**
Create a task. `TEXT` is the title and may carry `@tomorrow`, `@18:30`, `p1` or
`kal 6 baje`; see [Conventions](#conventions).

| Option | Meaning |
|---|---|
| `--desc TEXT` | description |
| `--due WHEN` | reminder: `2026-12-25 09:00`, `tomorrow 9am`, `in 2h` |
| `--priority 1..4` | 1 urgent to 4 normal (default 4) |
| `--cat NAME` | category; repeat for more than one |
| `--goal-id ID` | link it to a goal |
| `--goal-title TITLE` | title shown with the link (looked up from the id when omitted) |
| `--contact-name NAME` | person to contact |
| `--contact-phone NUMBER` | their number |
| `--contact-via sms\|whatsapp` | how to contact them |
| `--repeat daily\|weekdays\|weekly\|monthly\|yearly` | repeat; needs a reminder |
| `--repeat-interval N` | every N periods (default 1) |
| `--repeat-until WHEN` | last date that repeats |
| `--image PATH` | attach an image; repeat for more |

**`tasks save ID [TEXT] [options]`**
Change a task; `TEXT` replaces the title and the options are those of `add`.
An empty value clears `--desc`, `--due`, `--contact-via`, `--repeat` and the
image list; `--cat ""` puts the task back in *Main tasks* and `--goal-id ""`
unlinks the goal.

**`tasks done ID`**, **`tasks undone ID`**
Mark a task done or open again. A repeating task done prints the id of the
next occurrence as `nextOccurrenceId`.

**`tasks rm ID`**
Delete a task.

```bash
quibbit-bridge tasks add "Call Sam tomorrow 6pm p1" --cat Calls --contact-name Sam
quibbit-bridge tasks list --filter today --json
quibbit-bridge tasks done a1b2c3d4e5f6
```

## Habits

**`habits list [--date YYYY-MM-DD] [--include-deleted]`**
List habits with their state for the day: `checkedToday`, `streak`,
`stepsDone`/`stepsNeeded`, `blocker` (why it cannot be ticked yet),
`focusSecondsToday`, `checkedSubTasksToday` and `linkedTasksToday`.

**`habits add NAME [options]`**

| Option | Meaning |
|---|---|
| `--score N` | points per check-in, for the heatmap totals (default 1) |
| `--freq daily\|weekly\|monthly\|quarterly\|yearly` | how often it is due (default daily) |
| `--weekdays 1-7` | days it is due, comma separated, Monday is 1 |
| `--monthdays 1-31` | days of the month it is due |
| `--reminder WHEN` | time to be reminded, e.g. `09:00` or `tomorrow 9am` |
| `--type standard\|focus` | a plain habit or a focus timer |
| `--focus-min N` | focus target in minutes for `--type focus` (default 30) |
| `--subtask NAME` | sub-task; repeat for more. `--subtask "Fajr 5:30am"` adds a reminder |
| `--linked-task ID` | task id the habit counts; repeat for more |
| `--req-tasks N` | how many counted linked tasks complete the habit |

**`habits save ID [options]`**
Change a habit; the options are those of `add`. `--subtask ""` clears the
sub-tasks.

**`habits rm ID`**
Delete a habit. The phone removes its copy at the next sync.

**`habits check ID [--date D] [--reason TEXT]`**, **`habits uncheck ID`**, **`habits toggle ID`**
Tick a habit for a day (or untick it). `--reason` stores a note with the
check-in. Ticking is refused while sub-tasks or counted tasks are still
missing, and the error says how many.

**`habits subtask ID NAME [--date D]`**
Tick or untick one sub-task. Ticking the last one ticks the habit; unticking
one re-opens it.

**`habits task ID TASK_ID [--date D]`**
Count or uncount a task for the habit (the phone's task selector). Completing a
task linked with `--linked-task` counts it by itself.

**`habits focus ID --seconds N [--date D]`**
Record focus seconds for the day; the highest count of the day is kept.

**`habits pause ID [--start D] [--end D] [--reason TEXT]`**
Pause a habit for a range of days (default today to today). A paused habit does
not break the streak.

**`habits resume ID`**
End the pause that covers today.

**`habits heatmap [--days N]`**
Check-ins per day for the last `N` days, 7 to 365 (default 91): `cells` with
`date`, `count`, `points`, `focusSeconds` and a `level` from 0 to 4, plus
`last7Days` and the totals.

**`habits dailynote TEXT [--date D]`**
Write the note for a day.

```bash
quibbit-bridge habits add "Deep Work" --type focus --focus-min 45 --subtask Outline --subtask Code
quibbit-bridge habits subtask 5123 Outline      # the last sub-task ticks the habit
quibbit-bridge habits list --json
```

## Goals

**`goals list [--filter all|active|completed|overdue]`**
List goals. When a goal has linked tasks its progress is the share of them that
are done (`effectiveProgress`) and its status follows (`effectiveStatus`); the
linked tasks are listed too.

**`goals add TITLE [options]`**

| Option | Meaning |
|---|---|
| `--desc TEXT` | description |
| `--progress 0..1` | starting progress (linked tasks take over once there are any) |
| `--deadline WHEN` | deadline, e.g. `2027-03-01` (default 30 days from today) |
| `--category C` | category (default Personal) |
| `--color #rrggbb`, `--color-value N` | colour, as for notes |
| `--note-id ID` | link a note; repeat for more |
| `--task ID` | link an existing task; repeat for more |
| `--new-task TITLE` | create a task under the goal; repeat for more |

**`goals save ID [options]`**
Change a goal; the options are those of `add` plus `--status active|completed|overdue`.
`--task` replaces the linked list (pass the ids, or `""` to clear it); `--new-task`
adds new ones.

**`goals progress ID VALUE`**
Set progress by hand, 0 to 1. Refused while the goal has linked tasks: tick
those instead.

**`goals rm ID`**
Delete a goal; its tasks are unlinked, not deleted.

```bash
quibbit-bridge goals add "Ship Quibbit" --deadline 2027-01-31 --new-task "Update README"
quibbit-bridge goals list --filter active --json
```

## Media

**`media add FILE [--kind image|audio]`**
Copy an image or audio file into `~/.local/share/quibbit-bridge/media/`, named
by the first twelve hex digits of its SHA-256, and print the Markdown to put in
a note (`![label](file://…)` or `[🎧 label](file://…)` for audio). The kind is
taken from the extension unless you say `--kind`.

**`media list`**
List the stored media files.

## Peers and sync

**`peers list`**
List the manual peers, the peers it last synced with and the online Tailscale
machines.

**`peers add HOST`** — add a peer to dial on every sync. `HOST` is a host name or
address, or `host:port` when the port is not the configured `http_port`.

**`peers rm HOST`** — remove a manual peer.

**`sync [--peer HOST[:PORT]]`**
Sync now with every peer it knows (LAN discovery, Tailscale, manual peers and
the ones it synced with before), or only with `--peer`. Prints the peers it
reached and an `errors` list with the ones it could not.

**`status`**
Counts, ports, device name, pairing code, addresses (LAN and Tailscale), peers,
last sync, whether the service is running, and whether a firewall blocks the LAN
port.

**`when TEXT`**
Show how a reminder phrase is read: the `when` it becomes, a readable `label`
and whether it is already `past`.

**`pair [--reset] [--code CODE]`**
Show the pairing code, make a new one with `--reset` (the phone has to pair
again) or set one with `--code` (at least 8 letters and digits). Prints the
code, the computer's LAN and Tailscale addresses, and a ready-made `ufw`
command when the firewall blocks the LAN port.

**`net [--server URL] [--off]`**
Internet sync: `--server` sets the ntfy server used to find each other and as
relay, `--off` turns it off, no option shows the current settings.

**`daemon`**
The sync server, discovery, internet sync and the reminder loop — what the
systemd user service runs. Start it by hand only for debugging.

```bash
quibbit-bridge sync --peer 192.168.1.20:47831
quibbit-bridge peers add laptop:47831
quibbit-bridge pair --reset
quibbit-bridge net --server https://ntfy.example.com
```

## Backup

**`export`**
Print a full snapshot as JSON: `notes`, `tasks`, `habits`, `goals`,
`tombstones`, the media file names, device name and revision.

**`import FILE`**
Merge a snapshot made by `export` into the local store, the same way a sync
does. Prints whether anything changed.

```bash
quibbit-bridge export > quibbit-backup.json
quibbit-bridge import quibbit-backup.json --json
```

## Setup

**`setup`**, **`uninstall`**
Install the `quibbit-bridge` link and the user service (safe to run at every
start), or remove them along with the shortcut block. Your notes and tasks are
kept. `uninstall` prints the `omarchy plugin remove` command to run next.

**`shortcuts status|add|remove|later [--replace]`**
Manage the marked Quibbit block in `~/.config/hypr/bindings.lua`. `add` backs the
file up first and restores it if Hyprland reports a new config error;
`--replace` takes over combinations already in use; `later` hides the first-run
offer in the popup; `remove` takes out only the Quibbit block.

## Staging (for the interface)

While you paste an image or record your voice the interface writes temporary
files under `.staging/` in the data folder. These commands keep that folder
private (mode 0700, files 0600) and enforce the limits.

| Command | What it does |
|---|---|
| `staging paste MIME FILE [--max-bytes N] [--timeout S]` | copy an image from the clipboard; `MIME` is `image/png`, `image/jpeg` or `image/webp` (10 MiB and 5 s caps by default) |
| `staging record FILE` | record from the microphone until the process is stopped |
| `staging encode WAV OGG` | encode a recording to Opus with ffmpeg |
| `staging clean [--min-age S]` | remove staging files nobody is using (default 2 s idle) |

## Where the data lives

| Path | Contents |
|---|---|
| `~/.local/share/quibbit-bridge/` | `notes.json`, `tasks.json`, `habits.json`, `goals.json`, `tombstones.json`, `peers.json`, `meta.json`, `reminders.json`, `base_notes.json` |
| `~/.local/share/quibbit-bridge/media/` | images and audio referenced by notes and tasks |
| `~/.config/quibbit-bridge/config.json` | ports, pairing code, manual peers and the other settings listed in the README |

The same files are what synced devices exchange: editing them by hand is only
safe while the service and the interface are stopped.
