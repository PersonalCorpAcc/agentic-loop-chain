#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/run-code-rules.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The repository's own code rules, run on the pull request's head against its base before the
# agent starts (feature 009 FR-006): the profile's `gate.codeRules.command`, for example the agent
# kit's comment-and-test budget, `node .agents/scripts/diff-budget.mjs --base "$BASE"`.
#
# Exit 0 passes. Exit 1 is the rules saying no: the pull request goes to a person with what they
# said. Anything else is the rules failing to run, which is never read as a pass. The command's own
# files sit under a protected path in the kit's layout, so a change that weakens them is a
# person's already.
#
# Environment: CODE_RULES_COMMAND (empty: nothing runs), BASE (the base ref to compare with, e.g.
# `origin/dev`), WORKDIR (the checkout of the head).
# Outputs: result (pass, fail, error or off), findings (one per line: what a person is told).

set -euo pipefail
out="${GITHUB_OUTPUT:-/dev/stdout}"

if [ -z "${CODE_RULES_COMMAND:-}" ]; then
  echo "result=off" >>"$out"
  echo "findings=" >>"$out"
  exit 0
fi

log="$(mktemp)"
status=0
(cd "${WORKDIR:-.}" && BASE="$BASE" bash -c "$CODE_RULES_COMMAND") >"$log" 2>&1 || status=$?
cat "$log"

case "$status" in
  0) result=pass; findings="" ;;
  1)
    result=fail
    findings="the repository's code rules failed on this change: $(grep -v '^[[:space:]]*$' "$log" | awk 'NR <= 5' | tr '\n' ' ' | sed 's/ *$//')"
    ;;
  *)
    result=error
    findings="the repository's code rules could not run (exit ${status}), so a person must check them"
    ;;
esac

delimiter="RULES_$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
{
  echo "result=$result"
  printf 'findings<<%s\n%s\n%s\n' "$delimiter" "$findings" "$delimiter"
} >>"$out"
echo "Code rules: ${result}."
