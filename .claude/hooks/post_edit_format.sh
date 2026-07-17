#!/usr/bin/env bash
# PostToolUse hook: auto-format Ruby files after Edit/Write.
# Receives tool JSON on stdin; extracts file_path without requiring jq.
set -euo pipefail

payload=$(cat)
file=$(printf '%s' "$payload" | /usr/bin/python3 -c "import json,sys; print(json.load(sys.stdin).get('tool_input',{}).get('file_path',''))" 2>/dev/null || true)

[ -z "$file" ] && exit 0

case "$file" in
  */apps/api/*.rb)
    cd "$(dirname "$0")/../../apps/api" && bundle exec rubocop -A --fail-level fatal --format quiet "$file" >/dev/null 2>&1 || true
    ;;
esac
exit 0
