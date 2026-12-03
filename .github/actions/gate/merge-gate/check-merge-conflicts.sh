#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/check-merge-conflicts.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Does this pull request conflict with its base? (FR-108)
#
# Environment: GH_TOKEN, REPO, PR, POLL_SECONDS (default 5).
# Output: has_conflicts.

set -euo pipefail
# GitHub computes mergeability lazily and answers UNKNOWN to the first question after the base
# moves, which read as "no conflict": on a served repository (20/11/2026) the gate saw a DIRTY pull request
# as mergeable (FR-108). lib/mergeable asks until it knows and takes DIRTY as a conflict.
# shellcheck source=SCRIPTDIR/../../lib/mergeable/mergeable.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/mergeable/mergeable.sh"
MERGEABLE_POLL_SECONDS="${POLL_SECONDS:-5}"
read -r mergeable state _ <<<"$(pr_merge_state "$PR")"
echo "PR #$PR: mergeable=$mergeable, merge state=$state"
if merge_conflict "$mergeable" "$state"; then
  echo "has_conflicts=true" >> "$GITHUB_OUTPUT"
else
  echo "has_conflicts=false" >> "$GITHUB_OUTPUT"
fi
