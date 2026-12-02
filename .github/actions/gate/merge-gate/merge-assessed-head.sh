#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/merge-assessed-head.sh. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Merge the pull request at exactly the head the gate assessed (FR-155).
#
# `--match-head-commit` is the forge's own guard: it refuses the merge when the head is not the
# commit named. The commit named has to be the one the subject job read before the agent
# assessed anything. The step this replaces read the head again here and passed it straight
# back, which compared the head with itself and merged whatever had been pushed in between.
# A refusal fails the step, and the conclude job hands the pull request to a person (FR-139).
#
# Environment: GH_TOKEN, REPO, PR, MERGE_METHOD, HEAD_SHA (the assessed head).

set -euo pipefail

: "${REPO:?merge-assessed-head: REPO is required}"
: "${PR:?merge-assessed-head: PR is required}"
: "${MERGE_METHOD:?merge-assessed-head: MERGE_METHOD is required}"

if ! [[ "${HEAD_SHA:-}" =~ ^[0-9a-fA-F]{40}$ ]]; then
  echo "::error::PR #${PR}: no assessed head ('${HEAD_SHA:-}'), so nothing is merged."
  exit 1
fi

gh pr merge "$PR" --repo "$REPO" "--${MERGE_METHOD}" --match-head-commit "$HEAD_SHA"
echo "PR #${PR}: merged at ${HEAD_SHA} (${MERGE_METHOD})."
