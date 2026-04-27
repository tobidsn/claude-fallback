#!/usr/bin/env bash
set -euo pipefail

# Overridable for testing
CLAUDE_DIR="${CLAUDE_DIR:-$HOME/.claude}"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"
BACKUP_FILE="$CLAUDE_DIR/settings.json.bak.claudefallback"
LOCK_FILE="$CLAUDE_DIR/.claudefallback.lock"
FALLBACK_HOURS=5
FALLBACK_SECONDS=$((FALLBACK_HOURS * 3600))

cmd_switch()  { echo "switch: not implemented"; }
cmd_status()  { echo "status: not implemented"; }
cmd_restore() { echo "restore: not implemented"; }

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
