#!/usr/bin/env bash
# Cases for guard-bash.sh. Run: .claude/hooks/guard-bash.test.sh
# Each case: expected result (block, ask or allow) and the Bash command.
set -uo pipefail
hook="$(dirname "$0")/guard-bash.sh"
failed=0

check() {
  local expect=$1 cmd=$2 out code got=allow
  out=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$cmd" | "$hook" 2>/dev/null)
  code=$?
  [[ $code == 2 ]] && got=block
  [[ $out == *'"ask"'* ]] && got=ask
  if [[ $got != "$expect" ]]; then
    echo "FAIL expected $expect, got $got: $(tr '\n' ' ' <<<"$cmd" | head -c 90)"
    failed=1
  fi
}

trailer="Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
footer="🤖 Generated with [Claude Code](https://claude.com/claude-code)"

check block "git commit -m \"fix: x\" -m \"$trailer\""
check block "git -C /x commit -m \"fix: x

$trailer\""
check block "gh pr create --body-file - <<EOF
## What
x

$footer
EOF"
check block "gh -R o/r pr edit 5 --body \"$footer\""
check allow 'git commit -m "docs: explain that the hook rejects the generated with Claude Code footer"'
check allow 'git commit -m "fix: handle CLAUDE.md rules"'
check allow "grep -i \"$trailer\" log.txt"
check ask 'gh pr merge 101 --merge'
check ask 'cd "/x" && gh pr merge 104'
check ask 'gh -R owner/repo pr merge 104 --squash'
check ask 'gh api -X PUT repos/o/r/pulls/104/merge'
check allow 'gh pr view 104'
check allow 'gh pr checks 104 --watch'
check allow 'npm test'
check allow 'git log --grep merge'

[[ $failed == 0 ]] && echo "guard-bash: all cases pass"
exit $failed
