#!/usr/bin/env bash
# PreToolUse hook: block destructive commands in this repo.
# Exit 2 = block the tool call and surface the message to Claude.
set -euo pipefail

payload=$(cat)
cmd=$(printf '%s' "$payload" | /usr/bin/python3 -c "import json,sys; print(json.load(sys.stdin).get('tool_input',{}).get('command',''))" 2>/dev/null || true)

deny() { echo "$1" >&2; exit 2; }

case "$cmd" in
  *"db:drop"*|*"db:reset"*|*"db:schema:load"*)
    deny "Blocked: destructive DB command ($cmd). Use additive migrations; see CLAUDE.md → Database discipline." ;;
  *"push --force"*|*"push -f"*)
    deny "Blocked: force push. Never rewrite shared history; push a new branch instead." ;;
  *"git push"*" main"*|*"git push origin main"*)
    deny "Blocked: direct push to main. Push a feature/qa branch and open a PR." ;;
esac
exit 0
