#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/implement/check-implement-eligibility/check-eligibility.sh. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Is this issue one implement should start on now? Writes `eligible=true|false` to
# GITHUB_OUTPUT, and `blocked_by=#M #N` when open blockers are why it is not.
#
# Not when it is closed, not when it carries the `future` label, and not while an issue it
# names as `Blocked by #M` is still open (feature 007 X12).
#
# Environment: GH_TOKEN, ISSUE_NUMBER, GITHUB_REPOSITORY, GITHUB_OUTPUT, BASE_BRANCH, FUTURE_LABEL
# (the profile's `labels.future`; a profile may rename it, so the word is never matched literally).

set -euo pipefail

labels=$(gh issue view "$ISSUE_NUMBER" --repo "$GITHUB_REPOSITORY" --json labels \
  --jq '[.labels[].name]')

# A queued run executes long after it was dispatched, and the issue can be closed in between.
# Without this check the run claims a closed issue, burns an agent run on it and opens a pull
# request nobody asked for. The rule every worker shares (009 FR-018); unreadable is not open.
open="$(REPO="$GITHUB_REPOSITORY" GITHUB_OUTPUT=/dev/stdout \
  bash "$(dirname "${BASH_SOURCE[0]}")/../../forge/require-open-issue/require-open-issue.sh" | sed -n 's/^open=//p' | tail -n 1)"
if [ "$open" != true ]; then
  echo "eligible=false" >> "$GITHUB_OUTPUT"
  echo "::notice::Issue #$ISSUE_NUMBER is not open, or its state could not be read. Automated implementation skipped."
  exit 0
fi

future_label="${FUTURE_LABEL:-future}"
if jq -e --arg label "$future_label" 'index($label)' >/dev/null <<<"$labels"; then
  echo "eligible=false" >> "$GITHUB_OUTPUT"
  echo "::notice::Issue #$ISSUE_NUMBER has the ${future_label} label. Automated implementation skipped."
  exit 0
fi

# Refine writes `Blocked by #M` when order genuinely matters (feature 007 X12). Nothing read
# it, so a child could be implemented before the sibling it builds on had landed. A blocker
# counts until it has landed: closed, or merged into BASE_BRANCH (FR-151). One that cannot be
# read counts as open.
body=$(gh issue view "$ISSUE_NUMBER" --repo "$GITHUB_REPOSITORY" --json body --jq '.body // ""')
# Assigned first, so a parser that cannot run stops the check rather than reading no blockers.
open_blockers=$(bash "$(dirname "${BASH_SOURCE[0]}")/../../lib/blockers/open-blockers.sh" <<<"$body")
if [ -n "$open_blockers" ]; then
  echo "eligible=false" >> "$GITHUB_OUTPUT"
  echo "blocked_by=${open_blockers}" >> "$GITHUB_OUTPUT"
  echo "::notice::Issue #$ISSUE_NUMBER is blocked by ${open_blockers}; it starts when they land."
  exit 0
fi

echo "eligible=true" >> "$GITHUB_OUTPUT"
