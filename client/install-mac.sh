#!/bin/bash
set -eu

SERVER_URL=""
WEB_APP_URL=""
API_KEY=""
TOPIC=""
DEVICE_NAME="Mac"
SAVE_DIR=""
REPO_ARCHIVE_URL="https://github.com/hadarai9087-hub/aerodrop/archive/refs/heads/main.zip"

while [ $# -gt 0 ]; do
  case "$1" in
    --server)       SERVER_URL="${2:-}"; shift 2 ;;
    --web)          WEB_APP_URL="${2:-}"; shift 2 ;;
    --key)          API_KEY="${2:-}"; shift 2 ;;
    --topic)        TOPIC="${2:-}"; shift 2 ;;
    --name)         DEVICE_NAME="${2:-Mac}"; shift 2 ;;
    --save-dir)     SAVE_DIR="${2:-}"; shift 2 ;;
    --repo-archive) REPO_ARCHIVE_URL="${2:-}"; shift 2 ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [ -z "$SERVER_URL" ] || [ -z "$API_KEY" ] || [ -z "$TOPIC" ]; then
  echo "Missing required flags: --server, --key, --topic" >&2
  exit 1
fi

SERVER_URL="${SERVER_URL%/}"
if [ -z "$WEB_APP_URL" ]; then
  WEB_APP_URL="$SERVER_URL"
else
  WEB_APP_URL="${WEB_APP_URL%/}"
fi

CFG_DIR="$HOME/.config/aerodrop"
CFG_PATH="$CFG_DIR/config.json"
APP_DIR="$HOME/Library/Application Support/AeroDrop"
LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENTS/com.aerodrop.relay.plist"
LOG_DIR="$HOME/Library/Logs"
BIN_DIR="$HOME/.local/bin"

mkdir -p "$CFG_DIR" "$APP_DIR" "$LAUNCH_AGENTS" "$LOG_DIR" "$BIN_DIR"

TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/aerodrop-mac.XXXXXX")
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "[1/4] Downloading AeroDrop Mac client..."
/usr/bin/curl -fsSL "$REPO_ARCHIVE_URL" -o "$TMP_DIR/repo.zip"
/usr/bin/unzip -q "$TMP_DIR/repo.zip" -d "$TMP_DIR/extract"

CLIENT_DIR=""
for d in "$TMP_DIR"/extract/*/client; do
  if [ -d "$d" ]; then
    CLIENT_DIR="$d"
    break
  fi
done

if [ -z "$CLIENT_DIR" ]; then
  echo "Could not locate client directory inside archive." >&2
  exit 1
fi

cp "$CLIENT_DIR/mac-listener.sh" "$APP_DIR/mac-listener.sh"
cp "$CLIENT_DIR/mac-send.sh" "$APP_DIR/mac-send.sh"
chmod +x "$APP_DIR/mac-listener.sh" "$APP_DIR/mac-send.sh"

ln -sf "$APP_DIR/mac-send.sh" "$BIN_DIR/aerodrop"
if [ -d /usr/local/bin ] && [ -w /usr/local/bin ]; then
  ln -sf "$APP_DIR/mac-send.sh" /usr/local/bin/aerodrop
fi

echo "[2/4] Writing config (~/.config/aerodrop/config.json)..."
/usr/bin/osascript -l JavaScript - "$CFG_PATH" "$SERVER_URL" "$WEB_APP_URL" "$API_KEY" "$TOPIC" "$DEVICE_NAME" "$SAVE_DIR" "$HOME/Downloads" <<'EOF'
function run(argv) {
  ObjC.import('Foundation');
  var cfgPath = argv[0];
  var fm = $.NSFileManager.defaultManager;

  var prevSaveDir = '';
  var prevAutoCopy = true;
  if (fm.fileExistsAtPath(cfgPath)) {
    try {
      var oldData = fm.contentsAtPath(cfgPath);
      var oldStr = $.NSString.alloc.initWithDataEncoding(oldData, $.NSUTF8StringEncoding);
      var oldCfg = JSON.parse(ObjC.unwrap(oldStr));
      if (oldCfg.SaveDirectory) prevSaveDir = String(oldCfg.SaveDirectory);
      if (typeof oldCfg.AutoCopyText === 'boolean') prevAutoCopy = oldCfg.AutoCopyText;
    } catch (e) {}
  }

  var resolvedSaveDir = argv[6] ? argv[6] : (prevSaveDir || argv[7]);

  var cfg = {
    ServerUrl: argv[1],
    WebAppUrl: argv[2],
    ApiKey: argv[3],
    Topic: argv[4],
    DeviceName: argv[5] || 'Mac',
    SaveDirectory: resolvedSaveDir,
    AskEveryTime: false,
    AutoCopyText: prevAutoCopy
  };

  var out = JSON.stringify(cfg, null, 2) + '\n';
  var nsOut = $.NSString.alloc.initWithUTF8String(out);
  nsOut.writeToFileAtomicallyEncodingError(cfgPath, true, $.NSUTF8StringEncoding, null);
}
EOF
chmod 600 "$CFG_PATH"

echo "[3/4] Installing macOS background LaunchAgent..."
cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.aerodrop.relay</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${APP_DIR}/mac-listener.sh</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
  <key>StandardOutPath</key>
  <string>${LOG_DIR}/aerodrop.log</string>
  <key>StandardErrorPath</key>
  <string>${LOG_DIR}/aerodrop.err.log</string>
</dict>
</plist>
EOF

/usr/bin/plutil -lint "$PLIST_PATH" >/dev/null

echo "[4/4] Starting AeroDrop background listener..."
UID_NUM=$(id -u)
/bin/launchctl bootout "gui/$UID_NUM/com.aerodrop.relay" >/dev/null 2>&1 || /bin/launchctl unload "$PLIST_PATH" >/dev/null 2>&1 || true
sleep 0.5
if ! /bin/launchctl bootstrap "gui/$UID_NUM" "$PLIST_PATH" >/dev/null 2>&1; then
  /bin/launchctl load -w "$PLIST_PATH"
fi

echo ""
echo "AeroDrop is installed for '$DEVICE_NAME' ($TOPIC)!"
echo "Incoming drops save to ~/Downloads with native macOS notifications."
echo "Send from Terminal anytime with: aerodrop <file>"
