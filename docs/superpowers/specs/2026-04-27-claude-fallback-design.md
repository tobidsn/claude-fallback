# claude-fallback Design Spec
Date: 2026-04-27

## Overview

A shell script tool that lets users manually switch Claude Code to a fallback AI provider when hitting Anthropic's session rate limit (5-hour window), then automatically restores the original Anthropic config after 5 hours.

## Problem

Anthropic enforces a 5-hour session limit on Claude Code. When users hit it, they lose access until reset. This tool bridges that gap by routing to an alternative provider (e.g. minimax.io) and auto-restoring when the window expires.

## Structure

```
claude-fallback/
├── claude-fallback.sh     # single script, all logic
├── install.sh             # one-liner installer
└── README.md
```

## Commands

```bash
claude-fallback switch     # switch to fallback provider, start 5h timer
claude-fallback status     # show current state + time remaining
claude-fallback restore    # manually restore Anthropic config
```

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/user/claude-fallback/main/install.sh | sh
```

Install script:
1. Downloads `claude-fallback.sh` to `~/.local/bin/claude-fallback`
2. `chmod +x`
3. Detects shell (zsh/bash) → prints PATH instructions if needed
4. Prints env var setup reminder

Uninstall:
```bash
claude-fallback restore && rm ~/.local/bin/claude-fallback
```

## Configuration

User adds to `~/.zshrc` (or `~/.bashrc`) once:

```bash
export CLAUDE_FALLBACK_BASE_URL="https://api.minimax.io/anthropic"
export CLAUDE_FALLBACK_AUTH_TOKEN="your_token_here"
export CLAUDE_FALLBACK_TIMEOUT_MS="3000000"  # optional, default: 3000000
```

Script validates these vars exist at startup. Missing vars → clear error with setup instructions.

## Settings Management

Target file: `~/.claude/settings.json`

### On `switch`

1. Validate env vars present
2. Validate `~/.claude/settings.json` exists
3. Backup to `~/.claude/settings.json.bak.claudefallback`
4. Merge fallback keys into `env` block using `jq` (non-destructive — preserves all other user settings):
   ```json
   {
     "env": {
       "ANTHROPIC_BASE_URL": "<CLAUDE_FALLBACK_BASE_URL>",
       "ANTHROPIC_AUTH_TOKEN": "<CLAUDE_FALLBACK_AUTH_TOKEN>",
       "API_TIMEOUT_MS": "<CLAUDE_FALLBACK_TIMEOUT_MS>"
     }
   }
   ```
5. Write lockfile `~/.claude/.claudefallback.lock`:
   ```
   switched_at=<unix_timestamp>
   restores_at=<unix_timestamp + 18000>
   method=at|sleep
   at_job_id=<at job ID if method=at, for cancellation via atrm>
   pid=<background PID if method=sleep>
   ```
6. Start restore timer (see Timer section)

If already in fallback state: cancel existing timer, reset 5h window from now.

### On `restore`

1. Check lockfile exists — if not, exit silently (idempotent)
2. Check backup exists — if not, abort with warning (never blindly overwrite settings)
3. Remove fallback keys (`ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `API_TIMEOUT_MS`) from `env` block using `jq`
4. Delete lockfile

## Timer Mechanism

Script auto-detects available method:

```
command -v at → Method A
else          → Method B (with warning)
```

### Method A — `at` command (preferred)

```bash
echo "claude-fallback restore" | at now + 5 hours
```

Survives terminal close and system reboot. No warning shown to user.

### Method B — background `sleep` (fallback)

```bash
(sleep 18000 && claude-fallback restore) &
echo $! >> lockfile
```

Does NOT survive terminal close or reboot. Script shows warning:
```
⚠ `at` not found. Using background timer — restore will NOT survive terminal close or reboot.
  To restore manually: claude-fallback restore
```

## Status Output

```
● Fallback active
  Provider : https://api.minimax.io/anthropic
  Switched : 2026-04-27 14:32 +07:00
  Restores : 2026-04-27 19:32 +07:00 (4h 12m remaining)
  Timer    : at (persistent)
```
Timestamps use user's local timezone (via `date` command).

```
● Anthropic active (default)
  No fallback scheduled.
```

If method=sleep and PID is dead:
```
⚠ Fallback active but timer was lost (terminal/reboot).
  Run: claude-fallback restore   (to go back to Anthropic)
  Run: claude-fallback switch    (to reset 5h timer)
```

## Dependencies

- `bash` — v3.2+ (macOS default compatible)
- `jq` — for safe JSON patching. Script checks on startup:
  - Missing → error with install instructions (`brew install jq` / `apt install jq`)
- `at` — optional, for persistent timer

## Platform Support

- macOS (primary)
- Linux (secondary)
- Windows: not supported

## Error Handling

| Scenario | Behavior |
|---|---|
| Env vars not set | Error + setup instructions |
| `jq` not installed | Error + install instructions |
| `settings.json` not found | Error — Claude Code not configured |
| Backup missing at restore | Abort with warning |
| Already in fallback, `switch` called again | Cancel old timer, reset 5h |
| Timer PID dead (method B) | Warning in `status`, user prompted to act |

## Extensibility

README notes that `CLAUDE_FALLBACK_BASE_URL` accepts any OpenAI-compatible Anthropic proxy — not locked to minimax. Designed for community PRs to add provider-specific setup guides.
