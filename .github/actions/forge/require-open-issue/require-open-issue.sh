#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/forge/require-open-issue/require-open-issue.sh. Profile digest: 785a8c606d65. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Is the issue still open? (feature 009 FR-018) A queued run starts long after it was dispatched,
# and the issue can be closed in between; without this a closed issue starts a model, burns a run
# and writes to an issue nobody is reading. One rule for every worker: implement's eligibility,
# refine's and triage's reservation.
#
# Read three times before it counts as unreadable, and unreadable is not open: a run that cannot
# tell does not start (FR-150).
#
# Environment: GH_TOKEN, ISSUE_NUMBER, REPO (default GITHUB_REPOSITORY); RETRY_SECONDS for tests.
# Outputs: open (true or false), state (OPEN, CLOSED or unreadable).

set -euo pipefail
repo="${REPO:-${GITHUB_REPOSITORY:-}}"
out="${GITHUB_OUTPUT:-/dev/stdout}"

state=""
for attempt in 1 2 3; do
  if state="$(gh issue view "$ISSUE_NUMBER" --repo "$repo" --json state --jq '.state' 2>/dev/null)" && [ -n "$state" ]; then
    break
  fi
  state=""
  [ "$attempt" -lt 3 ] && sleep "${RETRY_SECONDS:-5}"
done

case "$state" in
  OPEN) open=true ;;
  CLOSED)
    open=false
    echo "::notice::Issue #${ISSUE_NUMBER} is closed; no agent is started on it."
    ;;
  *)
    open=false
    state=unreadable
    echo "::warning::Issue #${ISSUE_NUMBER}'s state could not be read three times; no agent is started on it."
    ;;
esac
{
  echo "open=$open"
  echo "state=$state"
} >>"$out"
