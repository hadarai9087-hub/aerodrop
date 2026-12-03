#!/bin/bash
set -eu

CFG_PATH="$HOME/.config/aerodrop/config.json"
if [ ! -f "$CFG_PATH" ]; then
  echo "AeroDrop is not configured yet (~/.config/aerodrop/config.json missing)." >&2
  exit 1
fi

read_cfg() {
  /usr/bin/osascript -l JavaScript - "$CFG_PATH" <<'EOF'
function run(argv) {
  ObjC.import('Foundation');
  var fm = $.NSFileManager.defaultManager;
  var data = fm.contentsAtPath(argv[0]);
  var str = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  var cfg = JSON.parse(ObjC.unwrap(str));
  return [
    String(cfg.ServerUrl || '').replace(/\/+$/, ''),
    String(cfg.ApiKey || ''),
    String(cfg.Topic || '')
  ].join('\n');
}
EOF
}

cfg=$(read_cfg)
SERVER_URL=$(printf '%s\n' "$cfg" | sed -n '1p')
API_KEY=$(printf '%s\n' "$cfg" | sed -n '2p')
MY_TOPIC=$(printf '%s\n' "$cfg" | sed -n '3p')

TARGET=""
TEXT_MSG=""
FILES=()

while [ $# -gt 0 ]; do
  case "$1" in
    --to|-t)
      TARGET="${2:-}"
      shift 2
      ;;
    --text|-m)
      TEXT_MSG="${2:-}"
      shift 2
      ;;
    --help|-h)
      echo "Usage: aerodrop [--to <device>] <file1> [file2 ...]"
      echo "       aerodrop [--to <device>] --text \"message or URL\""
      exit 0
      ;;
    *)
      FILES+=("$1")
      shift
      ;;
  esac
done

if [ -z "$TEXT_MSG" ] && [ ${#FILES[@]} -eq 0 ]; then
  echo "Usage: aerodrop [--to <device>] <file1> [file2 ...]" >&2
  exit 1
fi

DEVICES_JSON=$(/usr/bin/curl -fsS -H "X-API-Key: $API_KEY" "$SERVER_URL/api/devices")
PARSED=$(/usr/bin/osascript -l JavaScript - "$DEVICES_JSON" "$MY_TOPIC" "$TARGET" <<'EOF'
function run(argv) {
  var data = JSON.parse(argv[0]);
  var myTopic = argv[1] || '';
  var wanted = (argv[2] || '').toLowerCase();
  var list = (data.devices || []).filter(function(d) { return d.topic !== myTopic; });
  if (list.length === 0) return 'EMPTY';

  if (wanted) {
    var exact = list.filter(function(d) {
      return d.topic.toLowerCase() === wanted || d.name.toLowerCase() === wanted;
    });
    if (exact.length === 1) return 'CHOSEN\t' + exact[0].topic + '\t' + exact[0].name;
    var partial = list.filter(function(d) {
      return d.name.toLowerCase().indexOf(wanted) !== -1;
    });
    if (partial.length === 1) return 'CHOSEN\t' + partial[0].topic + '\t' + partial[0].name;
    return 'NOTFOUND';
  }

  if (list.length === 1) {
    return 'CHOSEN\t' + list[0].topic + '\t' + list[0].name;
  }

  return 'LIST\n' + list.map(function(d, idx) {
    return (idx + 1) + '\t' + d.topic + '\t' + d.name + '\t' + d.type;
  }).join('\n');
}
EOF
)

FIRST_LINE=$(printf '%s\n' "$PARSED" | head -n 1)
if [ "$FIRST_LINE" = "EMPTY" ]; then
  echo "No other devices found in AeroDrop." >&2
  exit 1
elif [ "$FIRST_LINE" = "NOTFOUND" ]; then
  echo "Target device '$TARGET' not found." >&2
  exit 1
fi

DEST_TOPIC=""
DEST_NAME=""
if [[ "$FIRST_LINE" == CHOSEN* ]]; then
  IFS=$'\t' read -r _ DEST_TOPIC DEST_NAME <<< "$FIRST_LINE"
else
  echo "Select target device:"
  printf '%s\n' "$PARSED" | tail -n +2 | while IFS=$'\t' read -r IDX _ DNAME DTYPE; do
    printf "  [%s] %s (%s)\n" "$IDX" "$DNAME" "$DTYPE"
  done
  printf "Choice [1]: "
  read -r CHOICE
  [ -z "$CHOICE" ] && CHOICE=1
  LINE=$(printf '%s\n' "$PARSED" | tail -n +2 | awk -F'\t' -v c="$CHOICE" '$1 == c {print; exit}')
  if [ -z "$LINE" ]; then
    echo "Invalid selection." >&2
    exit 1
  fi
  IFS=$'\t' read -r _ DEST_TOPIC DEST_NAME _ <<< "$LINE"
fi

if [ -n "$TEXT_MSG" ]; then
  printf '%s' "$TEXT_MSG" | /usr/bin/curl -fsS -X POST \
    -H "X-API-Key: $API_KEY" \
    -H "Content-Type: text/plain; charset=utf-8" \
    -H "Title: AeroDrop Mac" \
    --data-binary @- \
    "$SERVER_URL/$DEST_TOPIC" >/dev/null
  echo "Sent text to $DEST_NAME."
fi

for f in "${FILES[@]}"; do
  if [ ! -f "$f" ]; then
    echo "Skipping non-file: $f" >&2
    continue
  fi
  BASE=$(basename "$f")
  ENC_NAME=$(/usr/bin/osascript -l JavaScript - "$BASE" <<'EOF'
function run(argv) { return encodeURIComponent(argv[0]); }
EOF
)
  echo "Sending '$BASE' to $DEST_NAME..."
  /usr/bin/curl -f# -X PUT \
    -H "X-API-Key: $API_KEY" \
    -H "Title: AeroDrop Mac" \
    -T "$f" \
    "$SERVER_URL/$DEST_TOPIC?filename=$ENC_NAME" >/dev/null
  echo "Sent '$BASE' to $DEST_NAME."
done
