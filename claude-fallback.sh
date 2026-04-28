#!/usr/bin/env bash
set -euo pipefail

# Overridable for testing
CLAUDE_DIR="${CLAUDE_DIR:-$HOME/.claude}"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"
BACKUP_FILE="$CLAUDE_DIR/settings.json.bak.claudefallback"
LOCK_FILE="$CLAUDE_DIR/.claudefallback.lock"
FALLBACK_HOURS=5
FALLBACK_SECONDS=$((FALLBACK_HOURS * 3600))

check_deps() {
  if ! command -v jq &>/dev/null; then
    echo "Error: jq is required but not installed." >&2
    echo "  macOS: brew install jq" >&2
    echo "  Linux: apt install jq  or  yum install jq" >&2
    exit 1
  fi
}

check_env() {
  if [[ -z "${CLAUDE_FALLBACK_BASE_URL:-}" ]]; then
    echo "Error: CLAUDE_FALLBACK_BASE_URL is not set." >&2
    echo "  Add to ~/.zshrc: export CLAUDE_FALLBACK_BASE_URL=\"https://api.minimax.io/anthropic\"" >&2
    exit 1
  fi
  if [[ -z "${CLAUDE_FALLBACK_AUTH_TOKEN:-}" ]]; then
    echo "Error: CLAUDE_FALLBACK_AUTH_TOKEN is not set." >&2
    echo "  Add to ~/.zshrc: export CLAUDE_FALLBACK_AUTH_TOKEN=\"your_token_here\"" >&2
    exit 1
  fi
}

check_settings() {
  if [[ ! -f "$SETTINGS_FILE" ]]; then
    echo "Error: $SETTINGS_FILE not found. Is Claude Code configured?" >&2
    exit 1
  fi
}

backup_settings() {
  cp "$SETTINGS_FILE" "$BACKUP_FILE"
}

patch_settings() {
  local base_url="$1"
  local auth_token="$2"
  local timeout_ms="${CLAUDE_FALLBACK_TIMEOUT_MS:-3000000}"

  local tmp
  tmp="$(mktemp)"
  jq --arg url "$base_url" \
     --arg token "$auth_token" \
     --arg timeout "$timeout_ms" \
     '.env.ANTHROPIC_BASE_URL = $url |
      .env.ANTHROPIC_AUTH_TOKEN = $token |
      .env.API_TIMEOUT_MS = $timeout' \
     "$SETTINGS_FILE" > "$tmp"
  mv "$tmp" "$SETTINGS_FILE"
}

restore_settings() {
  local tmp
  tmp="$(mktemp)"
  jq 'del(.env.ANTHROPIC_BASE_URL, .env.ANTHROPIC_AUTH_TOKEN, .env.API_TIMEOUT_MS)' \
     "$SETTINGS_FILE" > "$tmp"
  mv "$tmp" "$SETTINGS_FILE"
}

write_lockfile() {
  local method="$1"
  local at_job_id="${2:-}"
  local pid="${3:-}"
  local now
  now="$(date +%s)"
  {
    echo "switched_at=$now"
    echo "restores_at=$((now + FALLBACK_SECONDS))"
    echo "method=$method"
    echo "at_job_id=$at_job_id"
    echo "pid=$pid"
  } > "$LOCK_FILE"
}

start_timer_at() {
  local job_output
  local script_path
  script_path="$(command -v claude-fallback 2>/dev/null || readlink -f "$0" 2>/dev/null || echo "$0")"
  job_output="$(echo "$script_path restore" | at now + ${FALLBACK_HOURS} hours 2>&1)"
  local job_id
  job_id="$(echo "$job_output" | grep -oE 'job [0-9]+' | awk '{print $2}')" || job_id=""
  write_lockfile "at" "$job_id" ""
}

start_timer_sleep() {
  echo "⚠ \`at\` not found. Using background timer — restore will NOT survive terminal close or reboot." >&2
  echo "  To restore manually: claude-fallback restore" >&2
  (sleep "$FALLBACK_SECONDS" && bash "$(command -v claude-fallback 2>/dev/null || echo "$0")" restore) &
  local bg_pid=$!
  write_lockfile "sleep" "" "$bg_pid"
}

start_timer() {
  if command -v at &>/dev/null; then
    start_timer_at
  else
    start_timer_sleep
  fi
}

cmd_switch() {
  check_deps
  check_env
  check_settings

  # Cancel existing timer if re-switching
  if [[ -f "$LOCK_FILE" ]]; then
    local method at_job_id pid
    method="$(_lockfile_val method)"
    at_job_id="$(_lockfile_val at_job_id)"
    pid="$(_lockfile_val pid)"
    [[ "$method" == "at" && -n "$at_job_id" ]] && atrm "$at_job_id" 2>/dev/null || true
    [[ "$method" == "sleep" && -n "$pid" ]] && kill "$pid" 2>/dev/null || true
    rm -f "$LOCK_FILE"
  fi

  backup_settings
  patch_settings "$CLAUDE_FALLBACK_BASE_URL" "$CLAUDE_FALLBACK_AUTH_TOKEN"
  start_timer

  echo "✓ Switched to fallback provider: $CLAUDE_FALLBACK_BASE_URL"
  echo "  Auto-restore scheduled in ${FALLBACK_HOURS}h."
}

_lockfile_val() {
  grep "^$1=" "$LOCK_FILE" 2>/dev/null | cut -d= -f2- || true
}

_format_ts() {
  local ts="$1"
  # macOS: date -r, Linux: date -d @
  date -r "$ts" "+%Y-%m-%d %H:%M %z" 2>/dev/null \
    || date -d "@$ts" "+%Y-%m-%d %H:%M %z" 2>/dev/null \
    || echo "$ts"
}

_remaining() {
  local restores_at="$1"
  local now
  now="$(date +%s)"
  local diff=$(( restores_at - now ))
  if [[ $diff -le 0 ]]; then
    echo "overdue"
    return
  fi
  local h=$(( diff / 3600 ))
  local m=$(( (diff % 3600) / 60 ))
  echo "${h}h ${m}m remaining"
}

cmd_status() {
  if [[ ! -f "$LOCK_FILE" ]]; then
    echo "● Anthropic active (default)"
    echo "  No fallback scheduled."
    return 0
  fi

  local method at_job_id pid switched_at restores_at
  method="$(_lockfile_val method)"
  at_job_id="$(_lockfile_val at_job_id)"
  pid="$(_lockfile_val pid)"
  switched_at="$(_lockfile_val switched_at)"
  restores_at="$(_lockfile_val restores_at)"

  # Detect lost sleep timer
  if [[ "$method" == "sleep" && -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; then
    echo "⚠ Fallback active but timer was lost (terminal closed or system rebooted)."
    echo "  Run: claude-fallback restore   (to go back to Anthropic)"
    echo "  Run: claude-fallback switch    (to reset ${FALLBACK_HOURS}h timer)"
    return 0
  fi

  local timer_label
  [[ "$method" == "at" ]] && timer_label="at (persistent)" || timer_label="sleep (non-persistent)"

  echo "● Fallback active"
  echo "  Provider : ${CLAUDE_FALLBACK_BASE_URL:-<not set>}"
  echo "  Switched : $(_format_ts "$switched_at")"
  echo "  Restores : $(_format_ts "$restores_at") ($(_remaining "$restores_at"))"
  echo "  Timer    : $timer_label"
}

cmd_restore() {
  [[ ! -f "$LOCK_FILE" ]] && return 0

  if [[ ! -f "$BACKUP_FILE" ]]; then
    echo "Error: backup file not found at $BACKUP_FILE. Aborting to protect your settings." >&2
    exit 1
  fi

  # Cancel scheduled timer before removing lockfile
  local method at_job_id pid
  method="$(_lockfile_val method)"
  at_job_id="$(_lockfile_val at_job_id)"
  pid="$(_lockfile_val pid)"
  [[ "$method" == "at" && -n "$at_job_id" ]] && atrm "$at_job_id" 2>/dev/null || true
  [[ "$method" == "sleep" && -n "$pid" ]] && kill "$pid" 2>/dev/null || true

  restore_settings
  rm -f "$LOCK_FILE"
  rm -f "$BACKUP_FILE"
}

usage() {
  echo "Usage: claude-fallback <command>"
  echo ""
  echo "Commands:"
  echo "  switch    Switch to fallback provider and start 5h restore timer"
  echo "  status    Show current provider state and time remaining"
  echo "  restore   Manually restore Anthropic config"
}

case "${1:-}" in
  switch)  cmd_switch ;;
  status)  cmd_status ;;
  restore) cmd_restore ;;
  *)       usage; exit 1 ;;
esac
