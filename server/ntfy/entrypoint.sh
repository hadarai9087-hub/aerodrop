#!/bin/sh
set -eu

mkdir -p /var/lib/ntfy /var/cache/ntfy/attachments
chmod 1777 /var/cache/ntfy/attachments

NTFY_USER="${NTFY_INTERNAL_USER:-aerodrop}"

if [ ! -f /var/lib/ntfy/user.db ]; then
  ntfy serve >/dev/null 2>&1 &
  NTFY_PID=$!
  i=0
  while [ ! -f /var/lib/ntfy/user.db ] && [ "$i" -lt 30 ]; do
    i=$((i + 1))
    sleep 0.2
  done
  kill "$NTFY_PID" >/dev/null 2>&1 || true
  wait "$NTFY_PID" >/dev/null 2>&1 || true
fi

if [ -n "${NTFY_INTERNAL_PASSWORD:-}" ]; then
  NTFY_PASSWORD="${NTFY_INTERNAL_PASSWORD}" ntfy user add --role=admin --ignore-exists "${NTFY_USER}" || true
  NTFY_PASSWORD="${NTFY_INTERNAL_PASSWORD}" ntfy user change-pass "${NTFY_USER}" >/dev/null 2>&1 || true
fi

exec ntfy serve
