# claude-fallback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a shell script that switches Claude Code to a fallback AI provider when hitting Anthropic's 5-hour session limit, then auto-restores after 5 hours.

**Architecture:** Single bash script (`claude-fallback.sh`) with subcommands (`switch`, `status`, `restore`). Settings are patched via `jq` non-destructively. Timer uses `at` if available, falls back to background `sleep` process. State persisted in a lockfile at `~/.claude/.claudefallback.lock`.

**Tech Stack:** bash 3.2+, jq, at (optional), bats-core (testing)

---

## File Map

| File | Responsibility |
|---|---|
| `claude-fallback.sh` | All runtime logic — validation, settings patch/restore, timer, commands |
| `install.sh` | One-liner installer: download script, chmod, PATH check, setup reminder |
| `tests/claude-fallback.bats` | Full bats test suite, uses temp dir to mock `~/.claude/` |
| `README.md` | Install, setup, usage, how it works |

---

## Task 1: Project Skeleton & Test Framework

**Files:**
- Create: `claude-fallback.sh`
- Create: `tests/claude-fallback.bats`

- [ ] **Step 1: Install bats-core locally for testing**

```bash
git submodule add https://github.com/bats-core/bats-core tests/bats
git submodule add https://github.com/bats-core/bats-support tests/test_helper/bats-support
git submodule add https://github.com/bats-core/bats-assert tests/test_helper/bats-assert
```

- [ ] **Step 2: Create the script skeleton**

Create `claude-fallback.sh`:

```bash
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
```

```bash
chmod +x claude-fallback.sh
```

- [ ] **Step 3: Create test file skeleton**

Create `tests/claude-fallback.bats`:

```bash
#!/usr/bin/env bats

setup() {
  load 'test_helper/bats-support/load'
  load 'test_helper/bats-assert/load'

  # Isolated temp dir per test — mocks ~/.claude/
  TEST_DIR="$(mktemp -d)"
  export CLAUDE_DIR="$TEST_DIR"

  # Minimal valid settings.json
  mkdir -p "$TEST_DIR"
  echo '{"env":{}}' > "$TEST_DIR/settings.json"

  # Script under test
  SCRIPT="$BATS_TEST_DIRNAME/../claude-fallback.sh"
}

teardown() {
  rm -rf "$TEST_DIR"
}

@test "unknown command shows usage and exits 1" {
  run bash "$SCRIPT" unknown
  assert_failure
  assert_output --partial "Usage:"
}
```

- [ ] **Step 4: Run tests — expect 1 passing**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `1 test, 0 failures`

- [ ] **Step 5: Commit**

```bash
git add claude-fallback.sh tests/ .gitmodules
git commit -m "feat: project skeleton with bats test framework"
```

---

## Task 2: Dependency & Environment Validation

**Files:**
- Modify: `claude-fallback.sh`
- Modify: `tests/claude-fallback.bats`

- [ ] **Step 1: Write failing tests for validation**

Add to `tests/claude-fallback.bats`:

```bash
@test "switch fails if jq not installed" {
  PATH_WITHOUT_JQ="$(echo "$PATH" | tr ':' '\n' | grep -v "$(dirname "$(command -v jq 2>/dev/null || echo /nonexistent)")" | tr '\n' ':')"
  run env PATH="$PATH_WITHOUT_JQ" bash "$SCRIPT" switch
  assert_failure
  assert_output --partial "jq"
}

@test "switch fails if CLAUDE_FALLBACK_BASE_URL not set" {
  run env -u CLAUDE_FALLBACK_BASE_URL \
          -u CLAUDE_FALLBACK_AUTH_TOKEN \
      bash "$SCRIPT" switch
  assert_failure
  assert_output --partial "CLAUDE_FALLBACK_BASE_URL"
}

@test "switch fails if CLAUDE_FALLBACK_AUTH_TOKEN not set" {
  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
          -u CLAUDE_FALLBACK_AUTH_TOKEN \
      bash "$SCRIPT" switch
  assert_failure
  assert_output --partial "CLAUDE_FALLBACK_AUTH_TOKEN"
}

@test "switch fails if settings.json does not exist" {
  rm "$TEST_DIR/settings.json"
  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
          CLAUDE_FALLBACK_AUTH_TOKEN="tok" \
      bash "$SCRIPT" switch
  assert_failure
  assert_output --partial "settings.json"
}
```

- [ ] **Step 2: Run — expect 4 failures**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

- [ ] **Step 3: Implement validation functions in `claude-fallback.sh`**

Add before `cmd_switch()`:

```bash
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
```

Replace `cmd_switch()` stub:

```bash
cmd_switch() {
  check_deps
  check_env
  check_settings
  echo "switch: not fully implemented"
}
```

- [ ] **Step 4: Run tests — expect all passing**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `5 tests, 0 failures`

- [ ] **Step 5: Commit**

```bash
git add claude-fallback.sh tests/claude-fallback.bats
git commit -m "feat: dependency and env var validation"
```

---

## Task 3: Settings Backup & Patch

**Files:**
- Modify: `claude-fallback.sh`
- Modify: `tests/claude-fallback.bats`

- [ ] **Step 1: Write failing tests**

Add to `tests/claude-fallback.bats`:

```bash
_env_switch() {
  env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
      CLAUDE_FALLBACK_AUTH_TOKEN="test-token" \
      bash "$SCRIPT" switch
}

@test "switch creates backup of settings.json" {
  run _env_switch
  assert [ -f "$TEST_DIR/settings.json.bak.claudefallback" ]
}

@test "switch patches ANTHROPIC_BASE_URL into settings.json" {
  _env_switch
  run jq -r '.env.ANTHROPIC_BASE_URL' "$TEST_DIR/settings.json"
  assert_output "https://api.minimax.io/anthropic"
}

@test "switch patches ANTHROPIC_AUTH_TOKEN into settings.json" {
  _env_switch
  run jq -r '.env.ANTHROPIC_AUTH_TOKEN' "$TEST_DIR/settings.json"
  assert_output "test-token"
}

@test "switch sets API_TIMEOUT_MS to default 3000000" {
  _env_switch
  run jq -r '.env.API_TIMEOUT_MS' "$TEST_DIR/settings.json"
  assert_output "3000000"
}

@test "switch preserves existing settings keys" {
  echo '{"env":{"SOME_OTHER_KEY":"kept"},"model":"sonnet"}' > "$TEST_DIR/settings.json"
  _env_switch
  run jq -r '.env.SOME_OTHER_KEY' "$TEST_DIR/settings.json"
  assert_output "kept"
  run jq -r '.model' "$TEST_DIR/settings.json"
  assert_output "sonnet"
}
```

- [ ] **Step 2: Run — expect 5 failures**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

- [ ] **Step 3: Implement `backup_settings` and `patch_settings` in `claude-fallback.sh`**

Add after `check_settings()`:

```bash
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
```

Update `cmd_switch()`:

```bash
cmd_switch() {
  check_deps
  check_env
  check_settings
  backup_settings
  patch_settings "$CLAUDE_FALLBACK_BASE_URL" "$CLAUDE_FALLBACK_AUTH_TOKEN"
  echo "switch: timer not implemented"
}
```

- [ ] **Step 4: Run tests — all passing**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `10 tests, 0 failures`

- [ ] **Step 5: Commit**

```bash
git add claude-fallback.sh tests/claude-fallback.bats
git commit -m "feat: settings backup and jq patch"
```

---

## Task 4: Settings Restore

**Files:**
- Modify: `claude-fallback.sh`
- Modify: `tests/claude-fallback.bats`

- [ ] **Step 1: Write failing tests**

Add to `tests/claude-fallback.bats`:

```bash
_env_restore() {
  env bash "$SCRIPT" restore
}

@test "restore exits silently if no lockfile" {
  run _env_restore
  assert_success
  assert_output ""
}

@test "restore aborts if backup file missing" {
  echo "switched_at=1000" > "$TEST_DIR/.claudefallback.lock"
  run _env_restore
  assert_failure
  assert_output --partial "backup"
}

@test "restore removes fallback keys from settings.json" {
  # Set up patched settings + backup
  cp "$TEST_DIR/settings.json" "$TEST_DIR/settings.json.bak.claudefallback"
  echo '{"env":{"ANTHROPIC_BASE_URL":"https://api.minimax.io/anthropic","ANTHROPIC_AUTH_TOKEN":"tok","API_TIMEOUT_MS":"3000000","KEEP":"yes"},"model":"sonnet"}' \
    > "$TEST_DIR/settings.json"
  echo "switched_at=1000" > "$TEST_DIR/.claudefallback.lock"

  _env_restore

  run jq 'has("ANTHROPIC_BASE_URL")' "$TEST_DIR/settings.json"
  assert_output "false"
  run jq -r '.env.KEEP' "$TEST_DIR/settings.json"
  assert_output "yes"
  run jq -r '.model' "$TEST_DIR/settings.json"
  assert_output "sonnet"
}

@test "restore deletes lockfile" {
  cp "$TEST_DIR/settings.json" "$TEST_DIR/settings.json.bak.claudefallback"
  echo "switched_at=1000" > "$TEST_DIR/.claudefallback.lock"
  _env_restore
  assert [ ! -f "$TEST_DIR/.claudefallback.lock" ]
}
```

- [ ] **Step 2: Run — expect 4 failures**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

- [ ] **Step 3: Implement `cmd_restore` in `claude-fallback.sh`**

Add `restore_settings()` function and replace `cmd_restore()` stub:

```bash
restore_settings() {
  local tmp
  tmp="$(mktemp)"
  jq 'del(.env.ANTHROPIC_BASE_URL, .env.ANTHROPIC_AUTH_TOKEN, .env.API_TIMEOUT_MS)' \
     "$SETTINGS_FILE" > "$tmp"
  mv "$tmp" "$SETTINGS_FILE"
}

cmd_restore() {
  # Idempotent — no lockfile means nothing to restore
  [[ ! -f "$LOCK_FILE" ]] && return 0

  if [[ ! -f "$BACKUP_FILE" ]]; then
    echo "Error: backup file not found at $BACKUP_FILE. Aborting to protect your settings." >&2
    exit 1
  fi

  restore_settings
  rm -f "$LOCK_FILE"
}
```

- [ ] **Step 4: Run tests — all passing**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `14 tests, 0 failures`

- [ ] **Step 5: Commit**

```bash
git add claude-fallback.sh tests/claude-fallback.bats
git commit -m "feat: restore command removes fallback keys and cleans lockfile"
```

---

## Task 5: Timer — Method A (`at`)

**Files:**
- Modify: `claude-fallback.sh`
- Modify: `tests/claude-fallback.bats`

- [ ] **Step 1: Write failing tests using a mock `at`**

Add to `tests/claude-fallback.bats`:

```bash
# Creates a fake `at` command in a temp bin dir, captures what was scheduled
_setup_mock_at() {
  export MOCK_AT_DIR="$(mktemp -d)"
  cat > "$MOCK_AT_DIR/at" <<'EOF'
#!/usr/bin/env bash
# Fake `at`: read stdin, write to a capture file, print job id
cat > "$MOCK_AT_DIR/at_stdin"
echo "job 42 at Mon Apr 27 19:32:00 2026" >&2
echo "42"
EOF
  chmod +x "$MOCK_AT_DIR/at"
  export PATH="$MOCK_AT_DIR:$PATH"
}

@test "timer_at writes lockfile with method=at and at_job_id" {
  _setup_mock_at
  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
          CLAUDE_FALLBACK_AUTH_TOKEN="tok" \
      bash "$SCRIPT" switch

  run grep "method=at" "$TEST_DIR/.claudefallback.lock"
  assert_success

  run grep "at_job_id=" "$TEST_DIR/.claudefallback.lock"
  assert_success
}

@test "timer_at schedules restore command" {
  _setup_mock_at
  env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
      CLAUDE_FALLBACK_AUTH_TOKEN="tok" \
      bash "$SCRIPT" switch

  run cat "$MOCK_AT_DIR/at_stdin"
  assert_output --partial "claude-fallback restore"
}
```

- [ ] **Step 2: Run — expect 2 failures**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

- [ ] **Step 3: Implement `start_timer_at` and `write_lockfile` in `claude-fallback.sh`**

Add after `restore_settings()`:

```bash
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
  job_output="$(echo "claude-fallback restore" | at now + ${FALLBACK_HOURS} hours 2>&1)"
  # Extract job number from `at` stderr output: "job 42 at ..."
  local job_id
  job_id="$(echo "$job_output" | grep -oE 'job [0-9]+' | awk '{print $2}' || echo "")"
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
```

Update `cmd_switch()`:

```bash
cmd_switch() {
  check_deps
  check_env
  check_settings

  # Cancel existing timer if re-switching
  if [[ -f "$LOCK_FILE" ]]; then
    local method at_job_id pid
    method="$(grep '^method=' "$LOCK_FILE" | cut -d= -f2)"
    at_job_id="$(grep '^at_job_id=' "$LOCK_FILE" | cut -d= -f2)"
    pid="$(grep '^pid=' "$LOCK_FILE" | cut -d= -f2)"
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
```

- [ ] **Step 4: Run tests — all passing**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `16 tests, 0 failures`

- [ ] **Step 5: Commit**

```bash
git add claude-fallback.sh tests/claude-fallback.bats
git commit -m "feat: at-based timer with lockfile and re-switch cancellation"
```

---

## Task 6: Timer — Method B (`sleep` fallback)

**Files:**
- Modify: `claude-fallback.sh`
- Modify: `tests/claude-fallback.bats`

- [ ] **Step 1: Write failing tests**

Add to `tests/claude-fallback.bats`:

```bash
_hide_at() {
  # Remove `at` from PATH for this test
  export PATH="$(echo "$PATH" | tr ':' '\n' | grep -v "^$(dirname "$(command -v at 2>/dev/null || echo /nonexistent)")$" | tr '\n' ':')"
}

@test "when at unavailable, lockfile has method=sleep and pid" {
  _hide_at
  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
          CLAUDE_FALLBACK_AUTH_TOKEN="tok" \
      bash "$SCRIPT" switch

  run grep "method=sleep" "$TEST_DIR/.claudefallback.lock"
  assert_success

  run grep -E "^pid=[0-9]+" "$TEST_DIR/.claudefallback.lock"
  assert_success
}

@test "when at unavailable, switch warns about non-persistent timer" {
  _hide_at
  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
          CLAUDE_FALLBACK_AUTH_TOKEN="tok" \
      bash "$SCRIPT" switch
  assert_output --partial "at"
  assert_output --partial "survive"
}
```

- [ ] **Step 2: Run — expect 2 failures**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

- [ ] **Step 3: Verify `start_timer_sleep` is already implemented**

The implementation from Task 5 already covers Method B. Run tests to confirm.

- [ ] **Step 4: Run tests — all passing**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `18 tests, 0 failures`

- [ ] **Step 5: Commit**

```bash
git add tests/claude-fallback.bats
git commit -m "test: sleep fallback timer coverage"
```

---

## Task 7: `status` Command

**Files:**
- Modify: `claude-fallback.sh`
- Modify: `tests/claude-fallback.bats`

- [ ] **Step 1: Write failing tests**

Add to `tests/claude-fallback.bats`:

```bash
@test "status shows Anthropic active when no lockfile" {
  run bash "$SCRIPT" status
  assert_success
  assert_output --partial "Anthropic active"
}

@test "status shows fallback active with provider when lockfile exists" {
  now="$(date +%s)"
  {
    echo "switched_at=$now"
    echo "restores_at=$((now + 18000))"
    echo "method=at"
    echo "at_job_id=42"
    echo "pid="
  } > "$TEST_DIR/.claudefallback.lock"

  run bash "$SCRIPT" status
  assert_output --partial "Fallback active"
  assert_output --partial "Provider"
}

@test "status shows time remaining" {
  now="$(date +%s)"
  {
    echo "switched_at=$now"
    echo "restores_at=$((now + 7200))"
    echo "method=at"
    echo "at_job_id=42"
    echo "pid="
  } > "$TEST_DIR/.claudefallback.lock"

  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
      bash "$SCRIPT" status
  assert_output --partial "remaining"
}

@test "status warns when sleep timer PID is dead" {
  {
    echo "switched_at=1000"
    echo "restores_at=1001"
    echo "method=sleep"
    echo "at_job_id="
    echo "pid=99999999"
  } > "$TEST_DIR/.claudefallback.lock"

  run bash "$SCRIPT" status
  assert_output --partial "timer was lost"
}
```

- [ ] **Step 2: Run — expect 4 failures**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

- [ ] **Step 3: Implement `cmd_status` in `claude-fallback.sh`**

Replace `cmd_status()` stub:

```bash
_lockfile_val() {
  grep "^$1=" "$LOCK_FILE" | cut -d= -f2-
}

_format_ts() {
  local ts="$1"
  date -r "$ts" "+%Y-%m-%d %H:%M %z" 2>/dev/null \
    || date -d "@$ts" "+%Y-%m-%d %H:%M %z" 2>/dev/null \
    || echo "$ts"
}

_remaining() {
  local restores_at="$1"
  local now
  now="$(date +%s)"
  local diff=$(( restores_at - now ))
  [[ $diff -le 0 ]] && echo "overdue" && return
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
```

- [ ] **Step 4: Run tests — all passing**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `22 tests, 0 failures`

- [ ] **Step 5: Commit**

```bash
git add claude-fallback.sh tests/claude-fallback.bats
git commit -m "feat: status command with time remaining and lost-timer detection"
```

---

## Task 8: install.sh

**Files:**
- Create: `install.sh`

- [ ] **Step 1: Create `install.sh`**

```bash
#!/usr/bin/env bash
set -euo pipefail

REPO="https://raw.githubusercontent.com/user/claude-fallback/main"
INSTALL_DIR="$HOME/.local/bin"
SCRIPT_NAME="claude-fallback"

echo "Installing claude-fallback..."

mkdir -p "$INSTALL_DIR"
curl -fsSL "$REPO/claude-fallback.sh" -o "$INSTALL_DIR/$SCRIPT_NAME"
chmod +x "$INSTALL_DIR/$SCRIPT_NAME"

echo "✓ Installed to $INSTALL_DIR/$SCRIPT_NAME"

# PATH check
if ! echo "$PATH" | tr ':' '\n' | grep -qx "$INSTALL_DIR"; then
  SHELL_RC=""
  if [[ "${SHELL:-}" == */zsh ]]; then
    SHELL_RC="$HOME/.zshrc"
  elif [[ "${SHELL:-}" == */bash ]]; then
    SHELL_RC="$HOME/.bashrc"
  fi

  echo ""
  echo "⚠ $INSTALL_DIR is not in your PATH."
  if [[ -n "$SHELL_RC" ]]; then
    echo "  Add this line to $SHELL_RC:"
    echo ""
    echo "    export PATH=\"\$HOME/.local/bin:\$PATH\""
    echo ""
    echo "  Then run: source $SHELL_RC"
  else
    echo "  Add $INSTALL_DIR to your PATH manually."
  fi
fi

echo ""
echo "Setup: add these to ~/.zshrc (or ~/.bashrc):"
echo ""
echo "  export CLAUDE_FALLBACK_BASE_URL=\"https://api.minimax.io/anthropic\""
echo "  export CLAUDE_FALLBACK_AUTH_TOKEN=\"your_token_here\""
echo ""
echo "Done. Run: claude-fallback switch"
```

```bash
chmod +x install.sh
```

- [ ] **Step 2: Manual smoke test**

```bash
# Dry run — check syntax only
bash -n install.sh && echo "syntax ok"
```

Expected: `syntax ok`

- [ ] **Step 3: Commit**

```bash
git add install.sh
git commit -m "feat: one-liner install script with PATH and setup guidance"
```

---

## Task 9: README

**Files:**
- Create: `README.md`

- [ ] **Step 1: Create `README.md`**

```markdown
# claude-fallback

Auto-switch Claude Code to a fallback AI provider when you hit Anthropic's 5-hour session limit. Restores automatically after 5 hours.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/user/claude-fallback/main/install.sh | sh
```

Requires: `bash`, `jq` (`brew install jq` / `apt install jq`). `at` is optional but recommended for persistent timers.

## Setup

Add to `~/.zshrc` (or `~/.bashrc`):

```bash
export CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic"
export CLAUDE_FALLBACK_AUTH_TOKEN="your_token_here"
```

Then `source ~/.zshrc`.

`CLAUDE_FALLBACK_BASE_URL` accepts any OpenAI-compatible Anthropic proxy — not locked to minimax.

## Usage

```bash
claude-fallback switch    # switch to fallback + start 5h restore timer
claude-fallback status    # show current state and time remaining
claude-fallback restore   # manually restore Anthropic config now
```

## How it works

1. `switch` backs up `~/.claude/settings.json`, patches the `env` block with your fallback provider credentials, and schedules an auto-restore after 5 hours
2. Claude Code picks up the new `env` block and routes requests to your fallback provider
3. After 5 hours (Anthropic's session reset window), the original config is restored automatically

Timer uses `at` if available (survives reboots), otherwise uses a background `sleep` process (lost on terminal close — a warning is shown).

## Uninstall

```bash
claude-fallback restore && rm ~/.local/bin/claude-fallback
```
```

- [ ] **Step 2: Commit**

```bash
git add README.md
git commit -m "docs: README with install, setup, usage, how it works"
```

---

## Task 10: End-to-End Smoke Test

**Files:**
- Modify: `tests/claude-fallback.bats`

- [ ] **Step 1: Write end-to-end test**

Add to `tests/claude-fallback.bats`:

```bash
@test "full switch → status → restore cycle" {
  # Switch
  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
          CLAUDE_FALLBACK_AUTH_TOKEN="test-tok" \
      bash "$SCRIPT" switch
  assert_success
  assert_output --partial "Switched to fallback"

  # Verify settings patched
  run jq -r '.env.ANTHROPIC_BASE_URL' "$TEST_DIR/settings.json"
  assert_output "https://api.minimax.io/anthropic"

  # Status shows fallback active
  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
      bash "$SCRIPT" status
  assert_output --partial "Fallback active"

  # Restore
  run bash "$SCRIPT" restore
  assert_success

  # Fallback keys removed
  run jq 'has("ANTHROPIC_BASE_URL")' "$TEST_DIR/settings.json"
  assert_output "false"

  # Status shows Anthropic active
  run bash "$SCRIPT" status
  assert_output --partial "Anthropic active"
}
```

- [ ] **Step 2: Run all tests**

```bash
./tests/bats/bin/bats tests/claude-fallback.bats
```

Expected: `23 tests, 0 failures`

- [ ] **Step 3: Commit**

```bash
git add tests/claude-fallback.bats
git commit -m "test: end-to-end switch→status→restore cycle"
```

---

## Self-Review Checklist

- [x] Spec: dependency check (jq, env vars, settings.json) → Task 2
- [x] Spec: backup + jq patch → Task 3
- [x] Spec: restore removes fallback keys → Task 4
- [x] Spec: at timer with job ID stored in lockfile → Task 5
- [x] Spec: sleep fallback with PID + warning → Task 6
- [x] Spec: re-switch cancels existing timer → Task 5 (cmd_switch)
- [x] Spec: status with time remaining + timezone → Task 7
- [x] Spec: status warns on dead sleep PID → Task 7
- [x] Spec: install.sh one-liner + PATH detection → Task 8
- [x] Spec: README with provider extensibility note → Task 9
- [x] `CLAUDE_FALLBACK_TIMEOUT_MS` optional with default 3000000 → Task 3 (`patch_settings`)
- [x] Idempotent restore (no lockfile = no-op) → Task 4
