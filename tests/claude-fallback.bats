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
