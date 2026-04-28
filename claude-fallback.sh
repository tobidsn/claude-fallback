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

cmd_switch() {
  check_deps
  check_env
  check_settings
  backup_settings
  patch_settings "$CLAUDE_FALLBACK_BASE_URL" "$CLAUDE_FALLBACK_AUTH_TOKEN"
  echo "switch: timer not implemented"
}

cmd_status()  { echo "status: not implemented"; }

cmd_restore() {
  [[ ! -f "$LOCK_FILE" ]] && return 0

  if [[ ! -f "$BACKUP_FILE" ]]; then
    echo "Error: backup file not found at $BACKUP_FILE. Aborting to protect your settings." >&2
    exit 1
  fi

  restore_settings
  rm -f "$LOCK_FILE"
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
