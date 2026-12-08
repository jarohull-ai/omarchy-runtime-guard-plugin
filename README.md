# Runtime Guard — Omarchy Shell Plugin (`jarohull.runtime-guard`)

Lightweight [Omarchy](https://omarchy.org/) shell (`omarchy-shell`) bar widget that monitors `$XDG_RUNTIME_DIR` (`/run/user/$UID` tmpfs) usage in **read-only mode by default** and helps you safely inspect and stop processes leaking large `(deleted)` file descriptors.

## Why?

On Linux/Wayland sessions managed by `uwsm`, `/run/user/$UID` is a small RAM-backed `tmpfs` (by default 10% of RAM). If an orphaned process (such as a stuck `pw-record` or recorder) keeps writing to a deleted file descriptor (`(deleted)`), it can fill `/run/user/$UID` to **100%**. When that happens, `wayland-wm-app-daemon.service` fails with `[Errno 28] No space left on device`, and applications can no longer be launched from the dock or app menu.

## Features

- **Read-only by default:** polling and clicking the bar indicator never signal processes or delete files automatically.
- **Compact color-coded square on the bar:**
  - **Green:** usage below warning threshold (default `< 50%`), no active leaks, and `wayland-wm-app-daemon.service` active.
  - **Yellow:** usage at or above warning threshold (default `50–79%`) or active `(deleted)` leak detected.
  - **Red:** usage at or above critical threshold (default `≥ 80%`) or `wayland-wm-app-daemon.service` failed.
- **Interactive candidate popup (Left-click):**
  - Lists specific processes owned by the current user holding open `(deleted)` files above the configured size threshold (default `20 MB`), showing `comm`, `PID`, and size in MB.
  - Requires **explicit two-step confirmation (`Stop` → `Confirm`)** per candidate before sending `SIGTERM`.
  - Re-verifies current user ownership (`/proc/<pid>`), process identity (`comm` and `starttime` ticks to prevent PID reuse), protected process exclusion, and active `(deleted)` open-file relationship immediately before signaling.
  - **Never deletes user or runtime files** from `/run/user/$UID`.
  - Offers an explicit **Restart app-daemon** button only when `wayland-wm-app-daemon.service` is inactive.
- **Middle-click:** forces an immediate read-only status refresh.
- **Configurable settings:** warning/critical thresholds, poll interval, and minimum leak size via `manifest.json` schema.

## Requirements

- [Omarchy](https://omarchy.org/) with `omarchy-shell`
- `lsof` (optional, for detecting open `(deleted)` file descriptors)

## Installation

```bash
git clone https://github.com/jarohull-ai/omarchy-runtime-guard-plugin.git \
  ~/.config/omarchy/plugins/jarohull.runtime-guard
```

Add `jarohull.runtime-guard` to your `~/.config/omarchy/shell.json` under `bar.layout.right` (or enable it in Omarchy Bar settings):

```json
{
  "id": "jarohull.runtime-guard"
}
```

## Removal

1. Remove `{"id": "jarohull.runtime-guard"}` from `~/.config/omarchy/shell.json`.
2. Delete the plugin directory:

```bash
rm -rf ~/.config/omarchy/plugins/jarohull.runtime-guard
```

## License

MIT — see [LICENSE](LICENSE).
