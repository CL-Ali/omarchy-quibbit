# Quibbit: User Guide

Quibbit keeps your **notes, tasks, habits and goals** on your phone and on your
Omarchy (Linux) computer, and syncs the two directly over your own network.
No account or cloud server is needed for this. To sync from anywhere, you can
also turn on [internet sync](#sync-from-anywhere-internet).

- [What you get](#what-you-get)
- [Install on the computer](#install-on-the-computer)
- [Connect the phone](#connect-the-phone)
- [Sync from anywhere (internet)](#sync-from-anywhere-internet)
- [See where each item came from](#see-where-each-item-came-from)
- [Daily use on the computer](#daily-use-on-the-computer)
- [Daily use on the phone](#daily-use-on-the-phone)
- [Troubleshooting](#troubleshooting)
- [Good to know](#good-to-know)

## What you get

| | What it does |
|---|---|
| **Notes** | Markdown notes with checklists, images and voice recordings; pin and hide notes |
| **Tasks** | Reminders, priority P1–P4, categories, repeats, images |
| **Habits** | Daily check-ins, sub-tasks with their own times, focus timer, pause, streaks |
| **Goals** | Progress that follows the tasks linked to the goal |
| **Sync** | Phone ↔ computer over Wi-Fi, Tailscale or the internet |

On the computer there are two screens: a small **top bar popup** for quick work,
and a **full screen** workspace.

| Bar popup | Full screen |
|---|---|
| ![Bar popup](images/popup.png) | ![Tasks in full screen](images/tasks.png) |

## Install on the computer

You need Omarchy and Python 3 (internet sync also needs `python-cryptography`).
These extras unlock features: `wl-clipboard` (paste images), `libnotify`
(reminders), PipeWire's `pw-record` (voice notes), `mpv` (audio playback).

```bash
omarchy plugin add https://github.com/CL-Ali/omarchy-quibbit.git --enable
```

The command `quibbit-bridge` and the sync service are then set up by themselves.

**Keyboard shortcuts.** Click the Quibbit icon in the bar and choose
**Add shortcuts** (key `a`), or **Not now** (key `s`). If some key combinations
are already in use, the popup lists them and you can replace them or add only the
free ones. Later you can use `quibbit-bridge shortcuts add` or
`quibbit-bridge shortcuts remove`.

![First run: shortcut offer and phone pairing code](images/setup.png)

To remove Quibbit, run `quibbit-bridge uninstall` and then
`omarchy plugin remove io.github.cl-ali.quibbit`. Your data is kept.

## Connect the phone

Both devices must be on the **same Wi-Fi** (or both on the same Tailscale network).

**On the computer**

```bash
quibbit-bridge pair
```

It shows a pairing code. Treat it like a password: anyone on your network who
has it can read and change your data.

**On the phone**

Install **I Can**, version 2.6.0 or newer, from
[Google Play](https://play.google.com/store/apps/details?id=com.stuckmedia.quibbit).

1. Make a backup first: **Settings → Backup**.
2. Open **Settings → Sync with computer**.
3. Type the code under **1. Pairing code** and tap **Pair**.
4. Wait a few seconds. The status changes to **Synced with … just now**.

If the computer is not found, type its address under **2. Computer address**
and tap **Add**. This command shows the address:

```bash
ip -4 -brief address
```

**If you use a firewall (ufw)**, allow your home network in. Replace
`192.168.1.0/24` with your own network, taken from the command above:

```bash
sudo ufw allow from 192.168.1.0/24 to any port 47831 proto tcp
sudo ufw allow from 192.168.1.0/24 to any port 47832 proto udp
```

**The first sync merges both sides.** Everything on the phone appears on the
computer and the other way round. Deleting an item on one device deletes it on
the other.

**New pairing code:** run `quibbit-bridge pair --reset`, then pair the phone again.

## Sync from anywhere (internet)

Use this when the phone is on mobile data or another Wi-Fi. The app picks the
route by itself, in this order:

| Route | When | What it carries |
|---|---|---|
| Wi-Fi / Tailscale | Both on the same network | Everything |
| Internet, direct | The two networks allow it (found with STUN) | Everything |
| Internet, relay | No direct path | Text only; photos and voice notes follow later |

**You need an [ntfy](https://ntfy.sh) server.** It helps the two devices find
each other and relays data when they cannot connect directly. Your own server is
best. The public `ntfy.sh` has a small daily message limit that relaying can use
up. A server behind a reverse proxy must allow **WebSockets**.

**Turn it on**

1. On the computer:

   ```bash
   quibbit-bridge net --server https://ntfy.example.com
   ```

2. At home, on the same Wi-Fi, open the app once and let it sync. The phone
   learns the server by itself. **Settings → Sync with computer** then shows
   **Away from home: Ready**.
3. Leave the computer on. Away from home, open the app and wait up to a minute,
   or tap **Sync now**. The status ends with **internet (direct)** or
   **internet (relay)**.

Turn it off with `quibbit-bridge net --off` (the phone learns this at its next
sync at home). Check it with `quibbit-bridge net`.

**Privacy.** Everything sent over the internet is encrypted (AES-256-GCM) with a
key made from your pairing code, so the ntfy server only holds unreadable text.
It, and the STUN servers (Google and Cloudflare by default, `stun_servers` in
`~/.config/quibbit-bridge/config.json`), can see your IP address. Keep the
pairing code secret: it is the only key.

## See where each item came from

Every note, task, habit and goal carries a label:

- **Phone**: it was created on the phone.
- **PC**: it was created on the computer.

The label shows where the item was **created**. Editing it on the other device
does not change the label. The computer always shows labels; the phone shows
them once it is paired.

## Daily use on the computer

### Open it

| Keys | Opens |
|---|---|
| `Super+Alt+Q` | Top bar popup |
| `Super+Alt+N` | New note |
| `Super+Alt+T` | Tasks |
| `Super+Alt+H` | Habits |
| `Super+Alt+O` | Goals |
| `?` | All shortcuts, inside the popup or full screen |

### Quick add

Type one line and press `Enter`. Time words become a reminder:

| You type | You get |
|---|---|
| `kal 6pm Ali ko call p1` | Task tomorrow at 6 pm, priority 1 |
| `in 30 min tea` | Reminder in 30 minutes |
| `parso report` | Due the day after tomorrow |
| `rozana walk` | A daily repeating task |

English and Roman Urdu words both work (`today`/`aaj`, `tomorrow`/`kal`,
`urgent`/`zaroori`).

### Keys in the popup

| Keys | Action |
|---|---|
| `1`–`5`, `←` `→` | Switch tab |
| `↑` `↓` or `j` `k` | Move |
| `Space` | Tick |
| `Enter` | Open |
| `/` | Search |
| `a` / `s` | First run: add shortcuts / not now |
| `t` / `n` | New task / new note |
| `f` | Full screen |
| `d` then `y` | Delete |
| `Esc` | Back or close |

### Keys in full screen

| Where | Keys |
|---|---|
| Everywhere | `1`–`4` or `Tab` switch tab (`Ctrl+1`–`4` on Tasks), `n` new, `Enter`/`e` edit, `/` search, `d` then `y` delete, `Esc` back |
| While editing | `Enter` or `Ctrl+Enter` save, `Esc` cancel, `Ctrl+V` paste image, `Ctrl+Shift+I` add image |
| Tasks | `Space` done, `t` quick add, `1`–`4` priority |
| Habits and goals | `Space` tick, `←` `→` choose sub-task or progress, `r` tick with a note, `f` focus timer, `p` pause or resume |
| Notes | `Ctrl+S` save, `Ctrl+E` preview / editor, `p` pin, `Ctrl+H` show hidden, `Ctrl+Y` copy, `Ctrl+R` record voice, `Ctrl+Shift+A` add audio |

### Habits with sub-tasks

![Habits](images/habits.png)

A habit with sub-tasks is complete only when **all** sub-tasks are ticked.
Pressing `Space` picks the next open sub-task; the last tick completes the habit.
When you add a sub-task you can give it a time, for example `Fajr 5:30am`.

### Goals and tasks

![Goals](images/goals.png)

Open a goal (`e`) to create new tasks for it or link existing ones. The goal's
progress then follows those tasks.

## Daily use on the phone

Use the app as usual. Keep it open for a moment when you want it to sync, or tap
**Settings → Sync with computer → Sync now**.

A habit that needs tasks asks you to pick them before **Complete Habit**.

## Troubleshooting

| Problem | What to do |
|---|---|
| "Pairing code does not match the computer" | Run `quibbit-bridge pair` and type the code again |
| "Cannot reach …" | Same Wi-Fi? Add the computer address by hand. Check the firewall rules above |
| "Cannot reach the computer over the internet" | Is the computer on and online? Does `quibbit-bridge net` show your server? |
| Internet sync is slow | The relay is in use; it syncs about every two minutes. **Sync now** does it at once |
| Internet sync log | `journalctl --user -u quibbit-bridge \| grep "internet sync"` |
| Nothing syncs | Open the app on the phone, then run `systemctl --user status quibbit-bridge` |
| No reminders on the computer | The sync service must be running |
| Popup or screen looks old after an update | `omarchy restart shell` |
| Status of the computer side | `quibbit-bridge status` |

## Good to know

- The phone syncs only while the app is open.
- Wi-Fi sync traffic is signed with your pairing code but **not encrypted**.
  Use a network you trust, or Tailscale. Internet sync is encrypted.
- Editing the same note on both devices at once can leave conflict markers
  (`<<<<<<<`) in it. Keep the lines you want and delete the markers.
- On the computer, finishing a linked task counts it for its habit by itself.
  On the phone you pick the task inside the habit.
- Computer data is in `~/.local/share/quibbit-bridge/`. To back it up:
  `quibbit-bridge export > quibbit-backup.json`
