# Running icloud-mcp on the Mac mini

This fork runs the whole thing on one always-on Mac mini: the server, the Mac helper (Reminders, Notes, Drive, Maps, Photos,
Messages, Health) and, optionally, the menu bar app. Pangolin publishes it at `https://icloud-mcp.culver.sh`, and Claude
(web, desktop, phone and Claude Duet) connects to it as a custom connector.

```
Claude (Anthropic cloud) ──HTTPS──▶ Pangolin ──▶ Newt on the Mac mini ──▶ server 127.0.0.1:8000 ──▶ iCloud (IMAP, SMTP, CalDAV, CardDAV)
                                                                              ▲
                                       Mac helper ──pinned TLS, 127.0.0.1:8001┘──▶ EventKit, Notes, Drive, Photos, Messages, Maps
```

Every area upstream offers is turned on. The switches that let an agent act for you without asking stay at upstream's
safe defaults: mail and calendar invitations wait for your approval, iMessage sending and Photos writes are off, and
Shortcuts need an allowlist. See `deploy/macos/icloud.env.example`.

## 1. Prepare the Mac mini

- **macOS 14 or later**, signed in to your Apple ID with Mail, Calendars, Contacts, Reminders, Notes, iCloud Drive,
  Photos and Messages turned on.
- **Never sleep:** System Settings > Energy: "Prevent automatic sleeping when the display is off" on, "Start up
  automatically after a power failure" on.
- **Log in automatically:** System Settings > Users & Groups > Automatically log in as your user. LaunchAgents and EventKit
  only run in a logged-in session. FileVault blocks automatic login, so after a reboot with FileVault on, someone has to log
  in once before anything works again.
- **Tools:** `xcode-select --install` (the helper compiles small Swift programs) and Homebrew, then `brew install uv`.

## 2. Install the server

```bash
git clone https://github.com/culpeppers/icloud-mcp.git ~/icloud-mcp
cd ~/icloud-mcp
deploy/macos/install-server.sh
```

You need an app-specific password first: https://account.apple.com > Sign-In and Security > App-Specific Passwords, label
it `icloud-mcp`. The installer asks for your Apple ID, name, time zone and a new **owner password** (12+ characters; you
type it when approving Claude and outgoing mail, it is not your Apple password). It then stores the app-specific password
in your login Keychain, checks the IMAP, SMTP and CalDAV logins (it sends nothing), and starts the LaunchAgent
`local.icloud-mcp.server`. At the end it prints the three values the Mac helper needs.

| What | Where |
| --- | --- |
| Settings | `~/.icloud-mcp/icloud.env` (mode 600) |
| App-specific password | login Keychain, service `icloud-mcp` |
| Data (OAuth clients, hashed tokens, outbox, audit log) | `~/Library/Application Support/icloud-mcp/data` |
| Log | `~/Library/Logs/icloud-mcp/server.log` |

To upgrade later: `git pull` in `~/icloud-mcp`, then run `deploy/macos/install-server.sh` again. It keeps your settings.

## 3. Install the Mac helper

While you are at the Mac and it is unlocked (macOS shows permission prompts):

```bash
cd ~/icloud-mcp/mac-helper
./install.sh
```

Answer with what `install-server.sh` printed: server `https://127.0.0.1:8001`, the `BRIDGE_TOKEN` from
`~/.icloud-mcp/icloud.env`, and the fingerprint. Allow the Reminders, Notes, Photos and Messages prompts. iCloud Drive and
Messages also need Full Disk Access for the helper's Python; `mac-helper/README.md` has the exact path and the Apple Health
Shortcut for your iPhone.

## 4. Publish it with Pangolin

1. Install **Newt** (Pangolin's site connector) on the Mac mini, or reuse an existing site that can reach it.
2. Create an **HTTP resource**: domain `icloud-mcp.culver.sh`, target `http://127.0.0.1:8000` on the Mac mini's site.
   If Newt runs on another machine, set `MCP_HOST` in `~/.icloud-mcp/icloud.env` to the Mac's LAN address, rerun the
   installer, and target `http://<mac-lan-ip>:8000` instead.
3. **Turn off Pangolin's authentication for this resource** (or add a Rules entry: Path `*`, action Bypass Auth). Claude's
   servers cannot pass Pangolin's SSO or PIN page. The server enforces its own OAuth: nothing works without your owner
   password.
   Optional hardening: bypass only CIDR `160.79.104.0/21` (Anthropic's outbound range) plus your own IPs, and block the rest.
   You must still reach `/authorize`, `/login` and `/dashboard` from your own browser.
4. Never publish ports 8001 (helper bridge) or 8002 (menu bar admin API). They stay on 127.0.0.1.

Check: `curl https://icloud-mcp.culver.sh/healthz` answers `ok`, and `curl -i https://icloud-mcp.culver.sh/mcp` answers
`401` with a `WWW-Authenticate` header (that is correct: it is asking for OAuth).

## 5. Connect Claude

1. On claude.ai (web or desktop): Settings > Connectors > Add custom connector, URL `https://icloud-mcp.culver.sh/mcp`.
   Custom connectors need a Pro, Max, Team or Enterprise plan; the phone app uses connectors added here but cannot add one.
2. Your server shows its approval page: enter the owner password.
3. In a new chat, ask "Check my iCloud connection." Then try Claude Duet, which uses the connectors on your Claude account.
4. In the connector's settings, set "ask before use" on the tools that send or delete.

Outgoing mail waits at `https://icloud-mcp.culver.sh/dashboard/approvals`. Bookmark it and add a passkey there under
Security.

## Troubleshooting

- **Login fails in the self-test:** the login name is the usual cause. Some accounts need the part before the @ for IMAP or
  SMTP: set `IMAP_USERNAME` / `SMTP_USERNAME` in `~/.icloud-mcp/icloud.env` and rerun the installer. Changing your Apple ID
  password revokes every app-specific password; store a new one with
  `~/Library/Application\ Support/icloud-mcp/venv/bin/icloud-mcp --env-file ~/.icloud-mcp/icloud.env --store-password`.
- **Claude says the connector failed:** `MCP_PUBLIC_URL` must match the public address exactly, and Pangolin must pass the
  `Host` header through unchanged. Check `~/Library/Logs/icloud-mcp/server.log` for `oauth:` lines.
- **Reminders say the Mac is offline:** `launchctl print gui/$(id -u)/local.icloud-mac-helper` and
  `~/Library/Logs/icloud-mac-helper/helper.log`.
- **Restart the server:** `launchctl kickstart -k gui/$(id -u)/local.icloud-mcp.server`.
- **Remove it:** `deploy/macos/uninstall-server.sh` (add `--purge` to delete settings, data and the Keychain entry).
