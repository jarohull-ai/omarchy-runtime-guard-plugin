# Runtime Guard — Omarchy Shell Plugin (`jarohull.runtime-guard`)

Lightweight [Omarchy](https://omarchy.org/) shell (`omarchy-shell`) bar widget that monitors `$XDG_RUNTIME_DIR` (`/run/user/$UID` tmpfs) usage and protects your desktop session from silent app-launch lockups.

## Why?

On Linux/Wayland sessions managed by `uwsm`, `/run/user/$UID` is a small RAM-backed `tmpfs` (by default 10% of RAM). If an orphaned process (such as a stuck `pw-record`, screen recorder, or audio helper) keeps writing to a deleted file descriptor (`(deleted)`), it can fill `/run/user/$UID` to **100%**. When that happens, `wayland-wm-app-daemon.service` fails with `[Errno 28] No space left on device`, and applications can no longer be launched from the dock or app menu.

**Runtime Guard** gives you an instant visual indicator on the bar and a safe, one-click cleanup.

## Features

- **Compact color-coded square on the bar:**
  - **Green:** usage below warning threshold (default `< 50%`) and `wayland-wm-app-daemon.service` active.
  - **Yellow:** usage at or above warning threshold (default `50–79%`).
  - **Red:** usage at or above critical threshold (default `≥ 80%`) or `wayland-wm-app-daemon.service` failed.
  - **Blue (transient):** cleanup in progress.
- **Informative tooltip:** shows usage percentage, MB used/total, active `(deleted)` leak count/size and top culprit process, plus daemon health.
- **One-click safe cleanup (Left-click):**
  - Terminates **only** non-critical user processes holding open `(deleted)` files larger than the configured threshold (default `20 MB`) in `/run/user/$UID`.
  - Protects critical session processes (`systemd`, `Hyprland`, `omarchy-shell`, `quickshell`, `pipewire`, `wireplumber`, `dbus-daemon`, `dbus-broker`, `uwsm`, `Xwayland`) and never touches sockets or subdirectories.
  - Removes stale large `*.wav` / `*.tmp` files (>10 min old) directly in `/run/user/$UID`.
  - Automatically restarts `wayland-wm-app-daemon.service` if it has stopped.
  - Sends a desktop notification with the amount of space freed.
- **Middle-click:** forces an immediate status refresh.
- **Configurable settings:** warning/critical thresholds, poll interval, and minimum leak size via `manifest.json` schema.

## Requirements

- [Omarchy](https://omarchy.org/) with `omarchy-shell`
- `lsof` (for detecting open `(deleted)` file descriptors)
- `libnotify` (`notify-send`, optional, for cleanup notifications)

## Installation

Clone into your Omarchy user plugins directory:

```bash
git clone https://github.com/jarohull-ai/omarchy-runtime-guard-plugin.git \
  ~/.config/omarchy/plugins/jarohull.runtime-guard
```

Then add `jarohull.runtime-guard` to your `~/.config/omarchy/shell.json` under `bar.layout.right` (or enable it in Omarchy Bar settings):

```json
{
  "id": "jarohull.runtime-guard"
}
```

## License

MIT — see [LICENSE](LICENSE).
