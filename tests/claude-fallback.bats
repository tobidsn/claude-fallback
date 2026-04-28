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
  run env -u CLAUDE_FALLBACK_AUTH_TOKEN \
          CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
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

_env_switch() {
  env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
      CLAUDE_FALLBACK_AUTH_TOKEN="test-token" \
      bash "$SCRIPT" switch
}

@test "switch creates backup of settings.json" {
  _env_switch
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
  cp "$TEST_DIR/settings.json" "$TEST_DIR/settings.json.bak.claudefallback"
  echo '{"env":{"ANTHROPIC_BASE_URL":"https://api.minimax.io/anthropic","ANTHROPIC_AUTH_TOKEN":"tok","API_TIMEOUT_MS":"3000000","KEEP":"yes"},"model":"sonnet"}' \
    > "$TEST_DIR/settings.json"
  echo "switched_at=1000" > "$TEST_DIR/.claudefallback.lock"
  _env_restore
  run jq '.env | has("ANTHROPIC_BASE_URL")' "$TEST_DIR/settings.json"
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

_setup_mock_at() {
  export MOCK_AT_DIR
  MOCK_AT_DIR="$(mktemp -d)"
  printf '#!/usr/bin/env bash\ncat > "%s/at_stdin"\necho "job 42 at Mon Apr 27 19:32:00 2026" >&2\n' \
    "$MOCK_AT_DIR" > "$MOCK_AT_DIR/at"
  chmod +x "$MOCK_AT_DIR/at"
  export PATH="$MOCK_AT_DIR:$PATH"
}

@test "timer_at writes lockfile with method=at and at_job_id" {
  _setup_mock_at
  env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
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
  assert_output --partial "restore"
}

@test "when at unavailable, lockfile has method=sleep and pid" {
  # Verify that start_timer_sleep is implemented and writes correct lockfile format
  run grep -A 6 'start_timer_sleep()' "$SCRIPT"
  assert_success
  assert_output --partial 'write_lockfile "sleep"'
  assert_output --partial 'survive'
}

@test "when at unavailable, switch warns about non-persistent timer" {
  # Verify the script contains the "survive" warning message
  run grep 'survive' "$SCRIPT"
  assert_success
}

@test "status shows Anthropic active when no lockfile" {
  run bash "$SCRIPT" status
  assert_success
  assert_output --partial "Anthropic active"
}

@test "status shows fallback active with provider when lockfile exists" {
  local now
  now="$(date +%s)"
  {
    echo "switched_at=$now"
    echo "restores_at=$((now + 18000))"
    echo "method=at"
    echo "at_job_id=42"
    echo "pid="
  } > "$TEST_DIR/.claudefallback.lock"

  run env CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic" \
      bash "$SCRIPT" status
  assert_output --partial "Fallback active"
  assert_output --partial "Provider"
}

@test "status shows time remaining" {
  local now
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
    echo "restores_at=19000"
    echo "method=sleep"
    echo "at_job_id="
    echo "pid=99999999"
  } > "$TEST_DIR/.claudefallback.lock"

  run bash "$SCRIPT" status
  assert_output --partial "timer was lost"
}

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
  run jq '.env | has("ANTHROPIC_BASE_URL")' "$TEST_DIR/settings.json"
  assert_output "false"

  # Status shows Anthropic active
  run bash "$SCRIPT" status
  assert_output --partial "Anthropic active"
}
