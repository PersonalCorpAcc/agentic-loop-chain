#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/sweeps/restart-held-for-blockers.sh. Profile digest: 785a8c606d65. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The belt's held-for-blockers sweep (moved out of the router's inline script, FR-174).
#
# Held for blockers (feature 007 X12): implement released an issue whose `Blocked by #M` was still
# open and said so with a marked comment. Once every blocker has landed -- its issue closed, or its
# change merged into the base branch implement starts from (FR-151) -- it is started again from
# here. Hourly is soon enough for work that was waiting anyway. Only what nothing holds: a person's
# hold or review, a run's reservation and an open pull request are theirs, and implement's reserve
# would strip review (FR-134).
#
# Started only as the orphan restart would start it (FR-159): the hold marker counts only from the
# App, whoever added the implement label may start an agent, and no change of this loop is open or
# merged for the issue. A list that cannot be read starts nothing.
#
# Reads: REPO, GH_TOKEN, DEFAULT_BRANCH, IMPLEMENT_LABEL, WORKING_LABEL, REVIEW_LABEL, HOLD_LABEL,
#        PR_PENDING_LABEL, BASE_BRANCH, BOT_LOGIN, BRANCH_STEM.
set -euo pipefail
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"

here="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=SCRIPTDIR/../../lib/loop-rules/loop-rules.sh
source "$here/../../lib/loop-rules/loop-rules.sh"
# shellcheck source=SCRIPTDIR/../../lib/router-dispatch/router-dispatch.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/router-dispatch/router-dispatch.sh"

if ! heads="$(loop_change_heads 2>/dev/null)"; then
  echo "::warning::The pull request list could not be read; nothing held for blockers is started this pass."
  exit 0
fi

gh issue list --repo "$REPO" --label "$IMPLEMENT_LABEL" --state open --limit 100 --json number,labels \
  --jq ".[] | select([.labels[].name] | (index(\"$WORKING_LABEL\") or index(\"$REVIEW_LABEL\") or index(\"$HOLD_LABEL\") or index(\"$PR_PENDING_LABEL\")) | not) | .number" |
  while IFS= read -r issue; do
    case "$issue" in '' | *[!0-9]*) continue ;; esac
    held=$(gh api "repos/$REPO/issues/$issue/comments?per_page=100" --paginate \
      --jq "${MARKERS_JQ} .[] | select(.user.login == \"${BOT_LOGIN:-}\" or .user.login == \"github-actions[bot]\") | select(.body | marker_present(\"implement-held-for-blockers\")) | .id" 2>/dev/null | grep -c . || true)
    [ "${held:-0}" -gt 0 ] || continue
    labeller_trusted "$issue" "$IMPLEMENT_LABEL" || continue
    if has_change_for "$issue" "$heads"; then
      echo "#$issue: a pull request from this loop is open or merged for it; not starting another."
      continue
    fi
    # Unreadable is not empty (FR-150): a body nobody could read is left for the next pass.
    body=$(gh issue view "$issue" --repo "$REPO" --json body --jq '.body // ""' 2>/dev/null) || {
      echo "::warning::#$issue: its body could not be read; leaving it for the next sweep."
      continue
    }
    still_open=$(BASE_BRANCH="$BASE_BRANCH" \
      bash "$here/../../lib/blockers/open-blockers.sh" <<<"$body") ||
      still_open="(its blockers could not be read)"
    if [ -n "$still_open" ]; then
      echo "#$issue is still blocked by ${still_open}."
      continue
    fi
    echo "Every blocker of #$issue has landed; starting its implementation."
    dispatch_route implement "issue-number=$issue" ||
      echo "::warning::Could not start #$issue; the next sweep will try again."
  done
