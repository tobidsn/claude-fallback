# claude-fallback

Auto-switch Claude Code to a fallback AI provider when you hit Anthropic's 5-hour session limit. Restores automatically after 5 hours.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/tobidsn/claude-fallback/main/install.sh | sh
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
