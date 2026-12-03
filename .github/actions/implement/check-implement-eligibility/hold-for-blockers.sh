#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/implement/check-implement-eligibility/hold-for-blockers.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Hold an issue for its blockers (feature 007 X12): release the working label, because an issue
# must not look in progress with nothing running, and say once what it is waiting for. It keeps
# the implement label; the router's hourly sweep starts it again when its blockers land (FR-151).
#
# Environment: GH_TOKEN, GITHUB_REPOSITORY, ISSUE_NUMBER, BLOCKED_BY (e.g. "#12, #13"),
# WORKING_LABEL, IMPLEMENT_LABEL.

set -euo pipefail
# Said, not fatal: the comment below is still worth writing, and a working label left on looks in
# progress until the stale-reservation sweep clears it (007 T182).
gh issue edit "$ISSUE_NUMBER" --repo "$GITHUB_REPOSITORY" --remove-label "$WORKING_LABEL" ||
  echo "::warning::#${ISSUE_NUMBER}: could not remove ${WORKING_LABEL}; the stale-reservation sweep will."
marker="<!-- implement-held-for-blockers -->"
already=$(gh api "repos/$GITHUB_REPOSITORY/issues/$ISSUE_NUMBER/comments?per_page=100" --paginate \
  --jq ".[] | select(.body | contains(\"$marker\")) | .id" | grep -c . || true)
if [ "${already:-0}" -eq 0 ]; then
  gh issue comment "$ISSUE_NUMBER" --repo "$GITHUB_REPOSITORY" --body "${marker}
Held: this issue is blocked by ${BLOCKED_BY}, which must land first. It keeps \`${IMPLEMENT_LABEL}\` and starts on its own once every blocker has landed: closed, or merged into the branch implement starts from."
fi
