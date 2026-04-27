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
