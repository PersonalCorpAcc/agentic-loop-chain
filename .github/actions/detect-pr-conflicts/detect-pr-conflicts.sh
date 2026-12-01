#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/detect-pr-conflicts/detect-pr-conflicts.sh. Profile digest: 2f3aa67d1219. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The router's conflict sweep (moved out of its inline script, FR-174). After a merge, every open
# bot pull request aimed at the branch that moved; otherwise the one pull request the event names.
#
# Reads: REPO, GH_TOKEN, DEFAULT_BRANCH, ACTION, EVENT_PR, MERGED_BASE, CI_WORKFLOW_NAME,
#        MERGE_GATE_ATTEMPTS, AUTO_MERGE_MODE, AUTO_MERGE_TARGETS.
set -euo pipefail

# The rules both merge-gate sweeps share, in one file (feature 007 WF-13): mergeability,
# the CI verdict with its conflict fallback, the verdict and attempt counts across every
# carried issue, the live-gate pre-filter and the dispatch.
# shellcheck source=SCRIPTDIR/../merge-gate-sweep/merge-gate-sweep.sh
. "$(dirname "${BASH_SOURCE[0]}")/../merge-gate-sweep/merge-gate-sweep.sh"

# Dispatch the Merge Gate for one pull request when it is an open, non-draft, bot-authored
# pull request on this repository that conflicts or whose CI failed. A conflicting pull
# request never gets a fresh CI run of its own, so the conflict is one arm of "needs the
# gate". A green, mergeable one is left to the reconcile belt and its own checks.
maybe_dispatch() {
  local pr="$1" meta head_sha head_ref ci ci_run_id ci_conclusion ci_finished
  [ -n "$pr" ] || return 0

  meta=$(gh api "repos/$REPO/pulls/$pr" \
    --jq '{state:.state, draft:.draft, bot:.user.type, head:(.head.repo.full_name // ""), sha:.head.sha, ref:.head.ref}' \
    2>/dev/null || echo '')
  [ -n "$meta" ] || return 0
  if [ "$(jq -r '.state' <<<"$meta")" != "open" ] \
    || [ "$(jq -r '.draft' <<<"$meta")" != "false" ] \
    || [ "$(jq -r '.bot'   <<<"$meta")" != "Bot" ] \
    || [ "$(jq -r '.head'  <<<"$meta")" != "$REPO" ]; then
    return 0
  fi
  head_sha=$(jq -r '.sha' <<<"$meta")
  head_ref=$(jq -r '.ref' <<<"$meta")

  # Only once CI has concluded: a conflict while CI is still running is the CI-completion
  # route's, and dispatching now would make the gate read a pending conclusion.
  if ! ci="$(gate_ci "$pr" "$head_sha" "$head_ref")"; then
    echo "PR #$pr has no concluded CI run; deferring to the CI-completion route."
    return 0
  fi
  IFS=$'\t' read -r ci_run_id ci_conclusion ci_finished <<<"$ci"

  if [ "$(mergeable_state "$pr")" != "CONFLICTING" ] && [ "$ci_conclusion" != "failure" ]; then
    # Mergeable and green: the reconcile belt and the PR's own checks finish it.
    return 0
  fi
  dispatch_gate_if_due "$pr" "$ci_run_id" "$ci_conclusion" "$ci_finished"
}

if [ "$ACTION" = "closed" ]; then
  # One branch just moved, so only the pull requests aimed at that branch can have
  # been invalidated: a merge into `dev` cannot conflict a promotion into `test`,
  # which is built on a tip that did not change (FR-037). Rescanning everything
  # open was a chain's worth of mergeability polls per merge -- six reads each,
  # five seconds apart -- and every gate it dispatched read a pull request whose
  # base was somewhere else.
  #
  # The base comes through the environment rather than the jq string, so a branch
  # name cannot close the quoting and add a filter of its own.
  gh api --paginate "repos/$REPO/pulls?state=open&per_page=100" \
    --jq '.[] | select(.user.type == "Bot" and .draft == false and .base.ref == env.MERGED_BASE) | .number' |
    while IFS= read -r pr; do
      # One pull request's failure is a warning, not the end of the sweep (FR-134).
      maybe_dispatch "$pr" || echo "::warning::PR #$pr could not be swept; the next sweep will try again."
    done
else
  maybe_dispatch "$EVENT_PR"
fi
