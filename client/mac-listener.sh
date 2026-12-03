#!/bin/bash
set -u

CFG_PATH="$HOME/.config/aerodrop/config.json"
APP_DIR="$HOME/Library/Application Support/AeroDrop"
STATE_FILE="$APP_DIR/last_id.txt"
DROPS_LOG="$HOME/Library/Logs/aerodrop-drops.log"

mkdir -p "$APP_DIR" "$HOME/Library/Logs"

read_config() {
  /usr/bin/osascript -l JavaScript - "$CFG_PATH" <<'EOF'
function run(argv) {
  ObjC.import('Foundation');
  var fm = $.NSFileManager.defaultManager;
  if (!fm.fileExistsAtPath(argv[0])) return '';
  var data = fm.contentsAtPath(argv[0]);
  if (!data || data.isNil()) return '';
  var str = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  if (!str || str.isNil()) return '';
  var cfg = JSON.parse(ObjC.unwrap(str));
  return [
    String(cfg.ServerUrl || '').replace(/\/+$/, ''),
    String(cfg.ApiKey || ''),
    String(cfg.Topic || ''),
    String(cfg.DeviceName || 'Mac'),
    String(cfg.SaveDirectory || ''),
    cfg.AutoCopyText ? '1' : '0'
  ].join('\n');
}
EOF
}

process_event() {
  local json_line="$1"
  local auto_copy="$2"
  local server_url="$3"
  /usr/bin/osascript -l JavaScript - "$json_line" "$auto_copy" "$server_url" <<'EOF'
function run(argv) {
  var ev;
  try {
    ev = JSON.parse(argv[0]);
  } catch (e) {
    return '';
  }
  if (!ev || ev.event !== 'message' || !ev.id) return '';

  var clean = function(s) {
    return String(s || '').replace(/[\r\n\t\x00-\x1f]/g, ' ').trim();
  };

  var id = clean(ev.id);
  var title = clean(ev.title || 'AeroDrop');
  var autoCopy = argv[1] === '1';
  var baseUrl = clean(argv[2] || '').replace(/\/+$/, '');

  if (ev.attachment && ev.attachment.url) {
    var rawUrl = clean(ev.attachment.url);
    if (rawUrl.indexOf('/') === 0 && baseUrl) {
      rawUrl = baseUrl + rawUrl;
    }
    if (!/^https?:\/\//i.test(rawUrl)) return '';
    var rawName = clean(ev.attachment.name || '')
      .replace(/[\/\\:*?"<>|]/g, '_')
      .replace(/^\.+/, '');
    if (!rawName || rawName === '.' || rawName === '..') {
      rawName = 'AeroDrop_' + id + '.bin';
    }
    return ['ATT', id, title, rawName, rawUrl].join('\t');
  }

  var msg = String(ev.message || '');
  if (!msg) return '';

  var app = Application.currentApplication();
  app.includeStandardAdditions = true;

  if (autoCopy) {
    try {
      app.setTheClipboardTo(msg);
    } catch (e) {}
  }

  var preview = clean(msg);
  if (preview.length > 140) preview = preview.slice(0, 137) + '...';
  try {
    app.displayNotification(preview, {
      withTitle: 'AeroDrop',
      subtitle: autoCopy ? 'Copied to clipboard' : title
    });
  } catch (e) {}

  return ['TXT', id, title, preview].join('\t');
}
EOF
}

notify_saved() {
  local filename="$1"
  /usr/bin/osascript -l JavaScript - "$filename" <<'EOF'
function run(argv) {
  var app = Application.currentApplication();
  app.includeStandardAdditions = true;
  try {
    app.displayNotification('Saved to Downloads: ' + argv[0], {
      withTitle: 'AeroDrop'
    });
  } catch (e) {}
}
EOF
}

unique_dest_path() {
  local dir="$1"
  local filename="$2"
  local candidate="$dir/$filename"
  if [ ! -e "$candidate" ]; then
    printf '%s' "$candidate"
    return
  fi

  local base ext n
  if [[ "$filename" == *.* && "$filename" != .* ]]; then
    base="${filename%.*}"
    ext=".${filename##*.}"
  else
    base="$filename"
    ext=""
  fi

  n=1
  while :; do
    candidate="$dir/$base ($n)$ext"
    if [ ! -e "$candidate" ]; then
      printf '%s' "$candidate"
      return
    fi
    n=$((n + 1))
  done
}

backoff=2
while :; do
  cfg_dump=$(read_config 2>/dev/null || true)
  if [ -z "$cfg_dump" ]; then
    sleep 10
    continue
  fi

  SERVER_URL=$(printf '%s\n' "$cfg_dump" | sed -n '1p')
  API_KEY=$(printf '%s\n' "$cfg_dump" | sed -n '2p')
  TOPIC=$(printf '%s\n' "$cfg_dump" | sed -n '3p')
  SAVE_DIR=$(printf '%s\n' "$cfg_dump" | sed -n '5p')
  AUTO_COPY=$(printf '%s\n' "$cfg_dump" | sed -n '6p')

  if [ -z "$SAVE_DIR" ]; then
    SAVE_DIR="$HOME/Downloads"
  fi
  mkdir -p "$SAVE_DIR"

  if [ -z "$SERVER_URL" ] || [ -z "$API_KEY" ] || [ -z "$TOPIC" ]; then
    sleep 10
    continue
  fi

  STREAM_URL="$SERVER_URL/$TOPIC/json"
  if [ -s "$STATE_FILE" ]; then
    LAST_ID=$(cat "$STATE_FILE" 2>/dev/null | tr -d '\r\n')
    if [ -n "$LAST_ID" ]; then
      STREAM_URL="$STREAM_URL?since=$LAST_ID"
    fi
  fi

  while IFS= read -r line; do
    [ -z "$line" ] && continue
    backoff=2
    parsed=$(process_event "$line" "$AUTO_COPY" "$SERVER_URL" 2>/dev/null || true)
    [ -z "$parsed" ] && continue

    IFS=$'\t' read -r KIND EV_ID EV_TITLE EV_ARG1 EV_ARG2 <<< "$parsed"
    if [ "$KIND" = "ATT" ] && [ -n "$EV_ARG2" ]; then
      TMP_DL=$(mktemp "${TMPDIR:-/tmp}/aerodrop-dl.XXXXXX")
      DL_OK=0
      if [[ "$EV_ARG2" == "$SERVER_URL/"* ]]; then
        /usr/bin/curl -fsSL -H "X-API-Key: $API_KEY" "$EV_ARG2" -o "$TMP_DL" && DL_OK=1
      else
        /usr/bin/curl -fsSL "$EV_ARG2" -o "$TMP_DL" && DL_OK=1
      fi
      if [ "$DL_OK" = "1" ]; then
        TARGET=$(unique_dest_path "$SAVE_DIR" "$EV_ARG1")
        mv "$TMP_DL" "$TARGET"
        printf '%s\n' "$EV_ID" > "$STATE_FILE"
        notify_saved "$(basename "$TARGET")" >/dev/null 2>&1 || true
      else
        rm -f "$TMP_DL"
      fi
    elif [ "$KIND" = "TXT" ]; then
      printf '%s\n' "$EV_ID" > "$STATE_FILE"
      printf '[%s] (%s) %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$EV_TITLE" "$EV_ARG1" >> "$DROPS_LOG"
    fi
  done < <(/usr/bin/curl -sSN --no-buffer --connect-timeout 15 --speed-time 120 --speed-limit 1 -H "X-API-Key: $API_KEY" "$STREAM_URL")

  sleep "$backoff"
  if [ "$backoff" -lt 30 ]; then
    backoff=$((backoff * 2))
  fi
done
