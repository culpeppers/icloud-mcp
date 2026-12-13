#!/bin/bash
# Installs the icloud-mcp SERVER on this Mac as a LaunchAgent (the Mac helper has its own installer in mac-helper/).
#
#   deploy/macos/install-server.sh            first install, or upgrade to the code in this checkout
#
# What it does:
#   1. Builds a private Python 3.12 environment with uv, from requirements.lock (hash-pinned) plus this checkout.
#   2. On first run: writes ~/.icloud-mcp/icloud.env (mode 600) from icloud.env.example, asking for your Apple ID,
#      name and owner password, generating the bridge token, and stores the app-specific password in the login Keychain.
#   3. Installs and (re)starts the LaunchAgent local.icloud-mcp.server.
# Re-running it keeps your env file and Keychain entry and only reinstalls the code and restarts the server.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
LABEL="local.icloud-mcp.server"
APP_DIR="$HOME/Library/Application Support/icloud-mcp"
VENV="$APP_DIR/venv"
DATA_DIR="$APP_DIR/data"
CFG_DIR="$HOME/.icloud-mcp"
ENV_FILE="$CFG_DIR/icloud.env"
LOG_DIR="$HOME/Library/Logs/icloud-mcp"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

[ "$(uname -s)" = "Darwin" ] || { echo "This installer is for macOS." >&2; exit 1; }
command -v uv >/dev/null || { echo "uv was not found. Install it with: brew install uv" >&2; exit 1; }

echo "==> Python environment in $VENV"
mkdir -p "$APP_DIR" "$LOG_DIR" "$(dirname "$PLIST")"
chmod 700 "$APP_DIR"
uv venv --quiet --allow-existing --python 3.12 "$VENV"
uv pip install --quiet --python "$VENV/bin/python" --require-hashes -r "$REPO/requirements.lock"
uv pip install --quiet --python "$VENV/bin/python" --no-deps --reinstall-package icloud-mcp-server "$REPO[passkey]"
"$VENV/bin/python" -c "import icloud_mcp, importlib.metadata as m; print('    icloud-mcp-server', m.version('icloud-mcp-server'))"

if [ -f "$ENV_FILE" ]; then
  echo "==> Keeping the existing settings: $ENV_FILE"
else
  echo "==> First install: settings go to $ENV_FILE"
  read -rp "Apple Account email (ICLOUD_USERNAME): " ICLOUD_USERNAME
  read -rp "Your name, as shown on mail you send: " ICLOUD_DISPLAY_NAME
  TZ_GUESS="$(readlink /etc/localtime | sed 's|.*/zoneinfo/||')"
  read -rp "Time zone [$TZ_GUESS]: " DEFAULT_TIMEZONE
  DEFAULT_TIMEZONE="${DEFAULT_TIMEZONE:-$TZ_GUESS}"
  while :; do
    read -rsp "Owner password (12+ characters; you type it to approve apps and outgoing mail. NOT your Apple password): " OWNER; echo
    read -rsp "Owner password again: " OWNER2; echo
    [ "$OWNER" = "$OWNER2" ] && [ "${#OWNER}" -ge 12 ] && break
    echo "The passwords differ or are shorter than 12 characters. Try again."
  done
  mkdir -p "$CFG_DIR"; chmod 700 "$CFG_DIR"
  (umask 077
   SRC="$HERE/icloud.env.example" DST="$ENV_FILE" U="$ICLOUD_USERNAME" N="$ICLOUD_DISPLAY_NAME" Z="$DEFAULT_TIMEZONE" O="$OWNER" \
   "$VENV/bin/python" - <<'PYEOF'
import json, os, re, secrets
values = {
    "ICLOUD_USERNAME": os.environ["U"].strip(),
    "ICLOUD_DISPLAY_NAME": os.environ["N"].strip(),
    "DEFAULT_TIMEZONE": os.environ["Z"].strip(),
    "MCP_OWNER_PASSWORD": os.environ["O"],
    "BRIDGE_TOKEN": secrets.token_urlsafe(32),
}
def quote(v):
    # The server reads a quoted value literally up to the closing quote; pick a quote character the value does not contain.
    for q in ('"', "'"):
        if q not in v:
            return q + v + q
    raise SystemExit("A value contains both kinds of quote; choose another.")
out = []
for line in open(os.environ["SRC"]).read().splitlines():
    m = re.match(r"^([A-Z_]+)=", line)
    if m and m.group(1) in values:
        line = f"{m.group(1)}={quote(values[m.group(1)])}"
    out.append(line)
with open(os.environ["DST"], "w") as f:
    f.write("\n".join(out) + "\n")
PYEOF
  )
  chmod 600 "$ENV_FILE"
  unset OWNER OWNER2
  echo "==> Storing the app-specific password in the login Keychain"
  echo "    Create one at https://account.apple.com (Sign-In and Security > App-Specific Passwords), label it 'icloud-mcp'."
  ICLOUD_USERNAME="$ICLOUD_USERNAME" "$VENV/bin/icloud-mcp" --store-password
fi

echo "==> Checking iCloud logins (reads only, sends nothing)"
DATA_DIR="$DATA_DIR" "$VENV/bin/python" - "$ENV_FILE" <<'PYEOF' || { echo "The self-test failed. Fix the login (docs/MAC_MINI_SETUP.md, Troubleshooting) and run this again." >&2; exit 1; }
import sys
from icloud_mcp.server import load_env_file
load_env_file(sys.argv[1])
from icloud_mcp import selftest
sys.argv = ["icloud-mcp-selftest"]
selftest.main()
PYEOF

echo "==> LaunchAgent $LABEL"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$VENV/bin/icloud-mcp</string>
    <string>--env-file</string>
    <string>$ENV_FILE</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>DATA_DIR</key><string>$DATA_DIR</string>
    <key>PYTHONUNBUFFERED</key><string>1</string>
  </dict>
  <key>WorkingDirectory</key><string>$APP_DIR</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOG_DIR/server.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/server.log</string>
</dict>
</plist>
EOF
plutil -lint "$PLIST" >/dev/null
UID_NUM="$(id -u)"
launchctl bootout "gui/$UID_NUM/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$PLIST"

MCP_HOST_VALUE="$(sed -n 's/^MCP_HOST=\([^ #]*\).*/\1/p' "$ENV_FILE" | tr -d '"'"'"'"' | tail -1)"
HEALTH_URL="http://${MCP_HOST_VALUE:-127.0.0.1}:8000/healthz"
echo "==> Waiting for the server"
for _ in $(seq 1 30); do
  if curl -fsS "$HEALTH_URL" >/dev/null 2>&1; then break; fi
  sleep 1
done
if curl -fsS "$HEALTH_URL" >/dev/null 2>&1; then
  echo "    Server is up ($HEALTH_URL)."
else
  echo "    The server did not answer at $HEALTH_URL. Check $LOG_DIR/server.log" >&2
  exit 1
fi
if [ -f "$DATA_DIR/bridge_fingerprint.txt" ]; then
  echo
  echo "Mac helper settings (for mac-helper/install.sh):"
  echo "  Server bridge address:  https://127.0.0.1:8001"
  echo "  Bridge token:           the BRIDGE_TOKEN line in $ENV_FILE"
  echo "  Fingerprint:            $(cat "$DATA_DIR/bridge_fingerprint.txt")"
fi
echo
echo "Next: docs/MAC_MINI_SETUP.md, step 3 (Mac helper) and step 4 (Pangolin)."
