#!/bin/zsh
# Builds the Mac side of Vault's Sync button, pairs it with the iPhone over USB, and runs it
# in the background at login. Re-run to update the helper or pair again.
# Full Disk Access is granted to the installed binary by hand.
set -euo pipefail
PHONE_ID="${1:?usage: install_vault_sync.sh PHONE_ID (list IDs with: xcrun devicectl list devices)}"
cd "${0:A:h}/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
HELPER_DIR="$HOME/Library/Application Support/VaultSync"
BIN="$HELPER_DIR/vault-sync"
PLIST="$HOME/Library/LaunchAgents/com.jd.vaultsync.plist"
DOMAIN="gui/$(id -u)"

swift build -c release --package-path SmsParser --product vault-sync
mkdir -p "$HELPER_DIR"
chmod 700 "$HELPER_DIR"
launchctl bootout "$DOMAIN/com.jd.vaultsync" 2>/dev/null || true
cp SmsParser/.build/release/vault-sync "$BIN"
# A stable signature keeps the Full Disk Access grant across rebuilds.
codesign --force --sign "Apple Development" --identifier com.jd.vaultsync "$BIN"

"$BIN" pair --phone "$PHONE_ID"

cat > "$PLIST" <<PLIST_END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>com.jd.vaultsync</string>
	<key>ProgramArguments</key>
	<array><string>$BIN</string><string>serve</string></array>
	<key>RunAtLoad</key><true/>
	<key>KeepAlive</key><true/>
	<key>ThrottleInterval</key><integer>30</integer>
</dict>
</plist>
PLIST_END
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "Installed and running: $BIN"
