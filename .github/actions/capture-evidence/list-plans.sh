#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/capture-evidence/list-plans.sh. Profile digest: 80ad1671f90b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The verification plans a pull request added or changed (feature 009 FR-027): the agent kit's
# `plan-verification` writes one beside each change, as `verification-plan.md`. A pull request with
# none has nothing to replay, and says so rather than failing.
#
# Environment: GH_TOKEN, REPO, PR. Outputs: found (true|false), plans (one path per line).

set -euo pipefail
out="${GITHUB_OUTPUT:-/dev/stdout}"
plans="$(gh api --paginate "repos/$REPO/pulls/$PR/files?per_page=100" \
  --jq '.[] | select(.status != "removed") | .filename' 2>/dev/null |
  grep -E '(^|/)verification-plan[.]md$' || true)"
existing=""
while IFS= read -r path; do
  [ -n "$path" ] && [ -f "$path" ] && existing="${existing}${existing:+$'\n'}${path}"
done <<<"$plans"
if [ -z "$existing" ]; then
  echo "found=false" >>"$out"
  echo "PR #${PR} adds or changes no verification plan; nothing to capture."
  exit 0
fi
delimiter="PLANS_$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
{
  echo "found=true"
  printf 'plans<<%s\n%s\n%s\n' "$delimiter" "$existing" "$delimiter"
} >>"$out"
printf 'Verification plans in PR #%s:\n%s\n' "$PR" "$existing"
