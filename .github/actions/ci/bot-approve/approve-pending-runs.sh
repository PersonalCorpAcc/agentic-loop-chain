#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/ci/bot-approve/approve-pending-runs.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Approve every workflow run waiting for approval on a bot pull request's branch (the router's
# bot-approve job).
#
# Environment: GH_TOKEN, REPO, BRANCH. Output: approved (how many runs were waiting).

set -euo pipefail

# shellcheck source=SCRIPTDIR/../../lib/approve-runs/approve-runs.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/approve-runs/approve-runs.sh"

mapfile -t run_ids < <(waiting_runs | awk -F'\t' -v b="$BRANCH" '$2 == b { print $1 }')

echo "approved=${#run_ids[@]}" >> "$GITHUB_OUTPUT"

if [ "${#run_ids[@]}" -eq 0 ]; then
  echo "No runs awaiting approval on branch $BRANCH"
  exit 0
fi

for run_id in "${run_ids[@]}"; do
  # A value that is not a run id is skipped; a refused approval ends the job, as it always did.
  case "$run_id" in '' | *[!0-9]*) approve_run "$run_id" || true; continue ;; esac
  approve_run "$run_id"
done
