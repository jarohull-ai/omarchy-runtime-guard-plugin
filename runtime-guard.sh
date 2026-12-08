#!/usr/bin/env bash
set -euo pipefail

UID_NUM="$(id -u)"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${UID_NUM}}"
PROTECTED_RE='^(systemd|Hyprland|omarchy-shell|quickshell|pipewire|wireplumber|dbus-daemon|dbus-broker|uwsm|Xwayland)$'

json_escape() {
  local s="${1:-}"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/ }"
  s="${s//$'\r'/ }"
  printf '%s' "${s}"
}

get_proc_start_ticks() {
  local pid="$1"
  [[ -r "/proc/${pid}/stat" ]] || return 1
  awk '{
    sub(/^[^)]*\) /, "");
    print $20;
  }' "/proc/${pid}/stat" 2>/dev/null
}

get_proc_comm() {
  local pid="$1"
  [[ -r "/proc/${pid}/comm" ]] || return 1
  tr -d '\r\n' < "/proc/${pid}/comm" 2>/dev/null
}

proc_owned_by_me() {
  local pid="$1"
  [[ -d "/proc/${pid}" ]] || return 1
  local owner
  owner="$(stat -c '%u' "/proc/${pid}" 2>/dev/null || true)"
  [[ "${owner}" == "${UID_NUM}" ]]
}

proc_holds_deleted_in_runtime() {
  local pid="$1"
  command -v lsof >/dev/null 2>&1 || return 1
  lsof -nP -p "${pid}" 2>/dev/null | grep -Fq "${RUNTIME_DIR}" && \
    lsof -nP -p "${pid}" 2>/dev/null | grep -F "${RUNTIME_DIR}" | grep -Fq "(deleted)"
}

get_status_json() {
  local min_leak_mb="${1:-20}"
  if ! [[ "${min_leak_mb}" =~ ^[0-9]+$ ]] || (( min_leak_mb < 1 )); then
    min_leak_mb=20
  fi
  local min_bytes=$((min_leak_mb * 1024 * 1024))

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
  local candidates_json=""

  if command -v lsof >/dev/null 2>&1; then
    while read -r pid sum_bytes; do
      [[ -z "${pid}" ]] && continue
      (( sum_bytes >= min_bytes )) || continue
      proc_owned_by_me "${pid}" || continue

      local comm start_ticks prot="false"
      comm="$(get_proc_comm "${pid}" || true)"
      start_ticks="$(get_proc_start_ticks "${pid}" || true)"
      [[ -n "${comm}" && -n "${start_ticks}" ]] || continue
      if [[ "${comm}" =~ ${PROTECTED_RE} ]]; then
        prot="true"
      fi

      deleted_count=$((deleted_count + 1))
      deleted_bytes=$((deleted_bytes + sum_bytes))
      if (( sum_bytes > max_bytes )); then
        max_bytes="${sum_bytes}"
        top_culprit="${comm}"
      fi

      local mb=$((sum_bytes / 1024 / 1024))
      local item
      item="$(printf '{"pid":%d,"comm":"%s","start_ticks":"%s","deleted_mb":%d,"protected":%s}' \
        "${pid}" "$(json_escape "${comm}")" "$(json_escape "${start_ticks}")" "${mb}" "${prot}")"
      if [[ -n "${candidates_json}" ]]; then
        candidates_json="${candidates_json},${item}"
      else
        candidates_json="${item}"
      fi
    done < <(lsof -nP "${RUNTIME_DIR}" 2>/dev/null | awk '/\(deleted\)/ && $7 ~ /^[0-9]+$/ { bytes[$2] += $7 } END { for (p in bytes) print p, bytes[p] }' | sort -k2,2nr)
  fi

  local deleted_mb=$((deleted_bytes / 1024 / 1024))
  local daemon_ok="true"
  if ! XDG_RUNTIME_DIR="${RUNTIME_DIR}" systemctl --user is-active --quiet wayland-wm-app-daemon.service 2>/dev/null; then
    daemon_ok="false"
  fi

  printf '{"pct":%d,"used_mb":%d,"total_mb":%d,"avail_mb":%d,"deleted_count":%d,"deleted_mb":%d,"top_culprit":"%s","daemon_ok":%s,"candidates":[%s]}\n' \
    "${pct:-0}" "${used_mb:-0}" "${total_mb:-0}" "${avail_mb:-0}" "${deleted_count}" "${deleted_mb}" "$(json_escape "${top_culprit}")" "${daemon_ok}" "${candidates_json}"
}

do_terminate() {
  local pid="${1:-}"
  local expected_comm="${2:-}"
  local expected_start="${3:-}"
  local min_leak_mb="${4:-20}"

  if ! [[ "${pid}" =~ ^[0-9]+$ ]] || [[ -z "${expected_comm}" ]] || [[ -z "${expected_start}" ]]; then
    echo "Invalid arguments" >&2
    exit 2
  fi

  # Verify current user ownership
  if ! proc_owned_by_me "${pid}"; then
    get_status_json "${min_leak_mb}"
    return 0
  fi

  # Verify process identity (comm + start_ticks to prevent PID reuse)
  local actual_comm actual_start
  actual_comm="$(get_proc_comm "${pid}" || true)"
  actual_start="$(get_proc_start_ticks "${pid}" || true)"
  if [[ "${actual_comm}" != "${expected_comm}" ]] || [[ "${actual_start}" != "${expected_start}" ]]; then
    get_status_json "${min_leak_mb}"
    return 0
  fi

  # Never signal protected session processes
  if [[ "${actual_comm}" =~ ${PROTECTED_RE} ]]; then
    get_status_json "${min_leak_mb}"
    return 0
  fi

  # Verify the process still holds an open (deleted) file in $XDG_RUNTIME_DIR
  if ! proc_holds_deleted_in_runtime "${pid}"; then
    get_status_json "${min_leak_mb}"
    return 0
  fi

  kill -TERM "${pid}" 2>/dev/null || true
  sleep 0.3
  get_status_json "${min_leak_mb}"
}

do_restart_daemon() {
  local min_leak_mb="${1:-20}"
  XDG_RUNTIME_DIR="${RUNTIME_DIR}" systemctl --user restart wayland-wm-app-daemon.service 2>/dev/null || true
  sleep 0.2
  get_status_json "${min_leak_mb}"
}

case "${1:-status}" in
  status)         get_status_json "${2:-20}" ;;
  terminate)      do_terminate "${2:-}" "${3:-}" "${4:-}" "${5:-20}" ;;
  restart-daemon) do_restart_daemon "${2:-20}" ;;
  *) echo "Usage: $0 {status [min_mb]|terminate <pid> <comm> <start_ticks> [min_mb]|restart-daemon [min_mb]}" >&2; exit 2 ;;
esac
