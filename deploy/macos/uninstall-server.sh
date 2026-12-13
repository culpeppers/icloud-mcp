#!/bin/bash
# Stops and removes the icloud-mcp server LaunchAgent and its Python environment.
#   deploy/macos/uninstall-server.sh            keeps settings (~/.icloud-mcp), data (OAuth clients, audit log) and the Keychain entry
#   deploy/macos/uninstall-server.sh --purge    also deletes those
set -euo pipefail
LABEL="local.icloud-mcp.server"
APP_DIR="$HOME/Library/Application Support/icloud-mcp"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$APP_DIR/venv"
if [ "${1:-}" = "--purge" ]; then
  ACCOUNT="$(sed -n 's/^ICLOUD_USERNAME=//p' "$HOME/.icloud-mcp/icloud.env" 2>/dev/null | tr -d '"'"'"'"' | tail -1)"
  [ -n "$ACCOUNT" ] && security delete-generic-password -s icloud-mcp -a "$ACCOUNT" >/dev/null 2>&1 || true
  rm -rf "$APP_DIR" "$HOME/.icloud-mcp" "$HOME/Library/Logs/icloud-mcp"
  echo "Removed the server, its settings, its data and the Keychain entry."
  echo "Also revoke the app-specific password at https://account.apple.com."
else
  echo "Removed the server. Settings in ~/.icloud-mcp and data in $APP_DIR/data were kept."
fi
