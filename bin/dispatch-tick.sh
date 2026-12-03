#!/usr/bin/env bash
set -u

case "$#:${1:-}" in
  1:--board) ;;
  *) echo "usage: $(basename "$0") --board" >&2; exit 2 ;;
esac

if ! command -v node >/dev/null 2>&1; then
  echo "node is not on PATH, so the board cannot be fetched." >&2
  exit 1
fi

exec node "$(dirname "$0")/board-client.mjs"
