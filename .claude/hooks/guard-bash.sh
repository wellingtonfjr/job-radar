#!/usr/bin/env bash
# PreToolUse hook for Bash (see .claude/settings.json). Turns two rules from
# CLAUDE.md into checks that don't depend on the model remembering them:
#
# 1. No AI attribution: a git commit or gh pr create/edit/comment command
#    whose text carries an AI co-author trailer or a "generated with" footer
#    is blocked (exit 2; the reason goes back to Claude, which retries
#    without it).
# 2. A person merges: a PR merge (`gh … pr merge`, or the merge endpoint
#    through `gh api`) asks the person, in every permission mode, since
#    merging to master deploys to production.
#
# Best effort: it reads the command text, so a merge hidden behind a script
# or a variable isn't seen. CI's commit check and the person merging are the
# backstops. Test cases: .claude/hooks/guard-bash.test.sh.
set -uo pipefail

input=$(cat)

# The command, decoded from the tool call's JSON (real newlines and quotes).
if command -v python3 >/dev/null; then
  cmd=$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("tool_input",{}).get("command",""))' <<<"$input" 2>/dev/null) || cmd=$input
elif command -v jq >/dev/null; then
  cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || cmd=$input
else
  cmd=$input
fi

writes_message='(^|[^[:alnum:]_-])(git([[:space:]]+[^[:space:]]+)*[[:space:]]+commit|gh([[:space:]]+[^[:space:]]+)*[[:space:]]+pr[[:space:]]+(create|edit|comment))([[:space:]]|$)'
# The trailer anywhere; the footer only where a line or a quoted string
# starts, so prose that merely mentions the rule isn't blocked.
attribution='co-authored-by:[^"'"'"']*(claude|anthropic)|(^|["'"'"'])[^[:alnum:]]*generated with \[?claude code'
merges='(^|[^[:alnum:]_-])gh([[:space:]]+[^[:space:]]+)*[[:space:]]+pr[[:space:]]+merge([[:space:]]|$)|gh[[:space:]]+api[^|;&]*pulls/[^/[:space:]]+/merge'

if grep -qE "$writes_message" <<<"$cmd" && grep -qiE "$attribution" <<<"$cmd"; then
  echo "Blocked: AI attribution in a commit or PR message. CLAUDE.md forbids the co-author trailer and the 'generated with' footer; remove them and retry." >&2
  exit 2
fi

if grep -qE "$merges" <<<"$cmd"; then
  cat <<'JSON'
{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"Merging to master deploys to production: a person confirms every merge (CLAUDE.md)."}}
JSON
fi
exit 0
