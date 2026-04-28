#!/usr/bin/env bash
set -euo pipefail

REPO="https://raw.githubusercontent.com/tobidsn/claude-fallback/main"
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
