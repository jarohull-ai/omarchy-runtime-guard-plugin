#!/usr/bin/env bash
set -euo pipefail

UID_NUM="$(id -u)"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${UID_NUM}}"
PROTECTED_RE='^(systemd|Hyprland|omarchy-shell|quickshell|pipewire|wireplumber|dbus-daemon|dbus-broker|uwsm|Xwayland)$'
MIN_LEAK_MB="${2:-20}"
if ! [[ "${MIN_LEAK_MB}" =~ ^[0-9]+$ ]] || (( MIN_LEAK_MB < 1 )); then
  MIN_LEAK_MB=20
fi
MIN_BYTES=$((MIN_LEAK_MB * 1024 * 1024))

get_status_json() {
  local df_line total_kb used_kb avail_kb pct_str pct
  df_line="$(df -Pk "${RUNTIME_DIR}" 2>/dev/null | awk 'NR==2 {print $2, $3, $4, $5}')"
  read -r total_kb used_kb avail_kb pct_str <<< "${df_line}"
  pct="${pct_str%\%}"
  local total_mb=$((total_kb / 1024))
  local used_mb=$((used_kb / 1024))
  local avail_mb=$((avail_kb / 1024))

  local deleted_count=0
  local deleted_bytes=0
  local top_culprit=""
  local max_bytes=0

  if command -v lsof >/dev/null 2>&1; then
    while read -r comm pid size; do
      [[ -z "${pid}" ]] && continue
      if (( size > MIN_BYTES )); then
        deleted_count=$((deleted_count + 1))
        deleted_bytes=$((deleted_bytes + size))
        if (( size > max_bytes )); then
          max_bytes="${size}"
          top_culprit="${comm}"
        fi
      fi
    done < <(lsof -nP "${RUNTIME_DIR}" 2>/dev/null | awk '/\(deleted\)/ && $7 ~ /^[0-9]+$/ {print $1, $2, $7}')
  fi

  local deleted_mb=$((deleted_bytes / 1024 / 1024))
  local daemon_ok="true"
  if ! XDG_RUNTIME_DIR="${RUNTIME_DIR}" systemctl --user is-active --quiet wayland-wm-app-daemon.service 2>/dev/null; then
    daemon_ok="false"
  fi

  printf '{"pct":%d,"used_mb":%d,"total_mb":%d,"avail_mb":%d,"deleted_count":%d,"deleted_mb":%d,"top_culprit":"%s","daemon_ok":%s}\n' \
    "${pct:-0}" "${used_mb:-0}" "${total_mb:-0}" "${avail_mb:-0}" "${deleted_count}" "${deleted_mb}" "${top_culprit}" "${daemon_ok}"
}

do_clean() {
  local before_kb after_kb freed_mb killed=0
  before_kb="$(df -Pk "${RUNTIME_DIR}" 2>/dev/null | awk 'NR==2 {print $3}')"

  # 1. Kill non-critical user processes holding large deleted files in /run/user/$UID
  if command -v lsof >/dev/null 2>&1; then
    local pids_to_kill=()
    while read -r comm pid size; do
      [[ -z "${pid}" ]] && continue
      if (( size > MIN_BYTES )) && ! [[ "${comm}" =~ ${PROTECTED_RE} ]]; then
        pids_to_kill+=("${pid}")
      fi
    done < <(lsof -nP "${RUNTIME_DIR}" 2>/dev/null | awk '/\(deleted\)/ && $7 ~ /^[0-9]+$/ {print $1, $2, $7}' | sort -u -k2,2)

    if (( ${#pids_to_kill[@]} > 0 )); then
      kill -TERM "${pids_to_kill[@]}" 2>/dev/null || true
      sleep 0.5
      for p in "${pids_to_kill[@]}"; do
        if kill -0 "${p}" 2>/dev/null; then
          kill -KILL "${p}" 2>/dev/null || true
        fi
        killed=$((killed + 1))
      done
    fi
  fi

  # 2. Remove stale large audio/temp files directly in /run/user/$UID (never subdirectories or sockets)
  find "${RUNTIME_DIR}" -maxdepth 1 -type f \( -name '*.wav' -o -name '*.tmp' \) -size +20M -mmin +10 -delete 2>/dev/null || true

  # 3. Ensure wayland-wm-app-daemon is running
  if ! XDG_RUNTIME_DIR="${RUNTIME_DIR}" systemctl --user is-active --quiet wayland-wm-app-daemon.service 2>/dev/null; then
    XDG_RUNTIME_DIR="${RUNTIME_DIR}" systemctl --user restart wayland-wm-app-daemon.service 2>/dev/null || true
  fi

  after_kb="$(df -Pk "${RUNTIME_DIR}" 2>/dev/null | awk 'NR==2 {print $3}')"
  freed_mb=$(( (before_kb - after_kb) / 1024 ))
  if (( freed_mb < 0 )); then freed_mb=0; fi

  if command -v notify-send >/dev/null 2>&1; then
    if (( killed > 0 || freed_mb > 0 )); then
      notify-send -a "Runtime Guard" "Wyczyszczono /run/user/${UID_NUM}" "Zwolniono ${freed_mb} MB (zamknięto procesów: ${killed})."
    else
      notify-send -a "Runtime Guard" "/run/user/${UID_NUM} jest czyste" "Brak wyciekających procesów ani dużych plików tymczasowych."
    fi
  fi

  get_status_json
}

case "${1:-status}" in
  status) get_status_json ;;
  clean)  do_clean ;;
  *) echo "Usage: $0 {status|clean}" >&2; exit 2 ;;
esac
