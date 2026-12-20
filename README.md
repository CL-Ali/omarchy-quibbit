# Quibbit for Omarchy

Notes, tasks, habits and goals in your Omarchy bar, synced with the
[**I Can** Android app](https://play.google.com/store/apps/details?id=com.stuckmedia.quibbit).
No account and no cloud storage: your data stays on your own devices.

![Quibbit: the full screen workspace and the bar popup](preview.png)

## Features

| | |
|---|---|
| **Notes** | Markdown, checklists, images, voice recordings, pinned and hidden notes |
| **Tasks** | Reminders, priority P1–P4, categories, repeats, quick add in English or Roman Urdu |
| **Habits** | Daily check-ins, timed sub-tasks, focus timer, pause, streaks, heatmap |
| **Goals** | Progress that follows the linked tasks |
| **Two screens** | A bar popup for quick work and a full screen workspace, both keyboard first |
| **Phone sync** | Over Wi-Fi, Tailscale, or the internet (direct, or an encrypted relay) |

| Tasks | Notes |
|---|---|
| ![Tasks](docs/images/tasks.png) | ![Notes](docs/images/notes.png) |
| **Habits** | **Goals** |
| ![Habits](docs/images/habits.png) | ![Goals](docs/images/goals.png) |

## Install

```bash
omarchy plugin add https://github.com/CL-Ali/omarchy-quibbit.git --enable
```

That is the whole installation. Click the Quibbit icon in the bar to start.

### What happens by itself

When the plugin starts, it:

| Creates | Purpose |
|---|---|
| `~/.local/bin/quibbit-bridge` | A link to the command inside the plugin |
| `~/.config/systemd/user/quibbit-bridge.service` | The service for phone sync and reminders; enabled and started |

It never replaces a file of the same name that you wrote yourself, and if you
disable the service it stays disabled.

### What happens only if you say yes

The first time you open the popup it offers to add keyboard shortcuts. Nothing
in your Hyprland configuration changes unless you choose **Add shortcuts**.

<img src="docs/images/setup.png" alt="First run: shortcut offer and phone pairing code" width="420">

| Keys | Opens |
|---|---|
| `Super+Alt+Q` | Bar popup |
| `Super+Alt+N` | New note |
| `Super+Alt+T` | Tasks |
| `Super+Alt+H` | Habits |
| `Super+Alt+O` | Goals |

If a combination is already in use, the popup names it and lets you replace it or
add only the free ones. The lines go into a marked block in
`~/.config/hypr/bindings.lua`, after a backup of that file.
Press `?` in either screen for every shortcut.

## Connect your phone

1. Install **I Can** from
   [Google Play](https://play.google.com/store/apps/details?id=com.stuckmedia.quibbit).
   Sync needs **version 2.6.0 or newer**.
2. Make a backup in the app: **Settings → Backup**.
3. On the computer, run `quibbit-bridge pair` to see your pairing code.
4. In the app, open **Settings → Sync with computer**, enter the code and tap
   **Pair**. Both devices must be on the same Wi-Fi or Tailscale network, or use
   internet sync (see [Sync away from home](#sync-away-from-home-optional)).

If `ufw` blocks the connection, `quibbit-bridge pair` says so. Allow your own
network (replace the example range with yours, from `ip -4 -brief address`):

```bash
sudo ufw allow from 192.168.1.0/24 to any port 47831 proto tcp
sudo ufw allow from 192.168.1.0/24 to any port 47832 proto udp
```

### Sync away from home (optional)

Internet sync needs an [ntfy](https://ntfy.sh) server, preferably your own:

```bash
quibbit-bridge net --server https://ntfy.example.com
```

Let the phone sync once at home so it learns the setting. Away from home it
connects directly where the networks allow it (STUN), and otherwise sends text
through the server, end-to-end encrypted. Details are in the
[user guide](docs/GUIDE.md#sync-from-anywhere-internet).

## Requirements

Omarchy with the shell plugin system, and Python 3.

| Package | Needed for | Without it |
|---|---|---|
| `python-cryptography` | Internet sync | Wi-Fi and Tailscale sync still work |
| `libnotify` | Reminder notifications | No desktop reminders |
| `wl-clipboard` | Pasting images | Add images from files |
| `pipewire` (`pw-record`) | Voice recordings | No recording |
| `mpv` | Audio playback | No playback |

```bash
omarchy pkg add python-cryptography libnotify wl-clipboard mpv
```

## Command line

```bash
quibbit-bridge tasks add "Call Sam tomorrow 6pm p1"
quibbit-bridge tasks list
quibbit-bridge notes add "First idea" --title "Ideas"
quibbit-bridge habits list
quibbit-bridge goals list
quibbit-bridge status
quibbit-bridge sync
quibbit-bridge export > quibbit-backup.json
quibbit-bridge pair --reset           # new pairing code
```

Add `--json` for machine-readable output, and `--help` after any command.
The [command line reference](docs/CLI.md) lists every command and option.

## Settings

Set on the Quibbit widget entry in `shell.json`:

| Key | Default | Meaning |
|---|---|---|
| `panelWidth` | `420` | Popup width |
| `maxRows` | `10` | Rows before the list scrolls |
| `defaultTab` | `today` | `today`, `notes`, `tasks`, `habits` or `goals` |
| `icon` | `󰎞` | Bar icon |
| `cliPath` | `quibbit-bridge` | Command used by the interface |

Network settings are in `~/.config/quibbit-bridge/config.json`: `http_port`,
`udp_port`, `lan_udp_sync`, `tailscale_sync`, `notifications`, `relay_url` and
`stun_servers`.

## Privacy and security

- Data is stored in `~/.local/share/quibbit-bridge/` on your computer and in the
  app on your phone. There is no account, analytics or hosted database.
- The service listens on TCP port 47831 and UDP port 47832. Every data request
  must be signed with your pairing code. Discovery messages on the local network
  contain the computer name and local addresses.
- **Wi-Fi sync is signed but not encrypted.** Use a network you trust, or
  Tailscale.
- **Internet sync is off until you set a server.** Its traffic is encrypted with
  AES-256-GCM using a key made from the pairing code. The ntfy server and the
  STUN servers (Google and Cloudflare by default) can see your IP address.
- Treat the pairing code like a password.

Like every Omarchy plugin, Quibbit runs with your user's permissions. Read the
code before installing if you want to check any of this.

## Update

```bash
omarchy plugin update io.github.cl-ali.quibbit
```

The service restarts on the new version by itself.

## Remove

Run these in order:

```bash
quibbit-bridge uninstall                       # service, command link, shortcuts
omarchy plugin remove io.github.cl-ali.quibbit
```

Your notes and tasks are kept. To delete them too:

```bash
rm -r ~/.local/share/quibbit-bridge ~/.config/quibbit-bridge
```

## Troubleshooting

| Problem | What to do |
|---|---|
| `quibbit-bridge` not found | Run `~/.config/omarchy/plugins/io.github.cl-ali.quibbit/install.sh` |
| Phone cannot find the computer | Same network? Check the firewall rules above, or enter the computer's address in the app |
| No reminders, nothing syncs | `systemctl --user status quibbit-bridge` |
| Internet sync | `quibbit-bridge net`, then `journalctl --user -u quibbit-bridge` |
| Interface looks old after an update | `omarchy restart shell` |

The [user guide](docs/GUIDE.md) covers daily use in detail.

## Development

```bash
python3 -m unittest discover -s tests -p 'test_*.py'
omarchy plugin validate .
```

## License

[MIT](LICENSE)
