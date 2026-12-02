#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/mergeable/mergeable.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Whether a pull request can merge, asked the one way (deep review X-06). Sourced, never run. Three
# copies polled it three ways -- six or eight tries, on `mergeable` or on `mergeStateStatus` -- and
# disagreed on DIRTY: the merge gate called a DIRTY pull request conflicting, the belt's sweep did
# not, so the belt could pass over a conflict the gate would have resolved.
#
# GitHub computes mergeability on demand. The first read of a pull request nobody has opened
# recently answers UNKNOWN while it works the answer out in the background, and believing it is
# how "not conflicting" was reported for exactly the pull requests that were (loopscope,
# 20/11/2026, FR-108). So it is asked until both fields are known.
#
# Reads: REPO, GH_TOKEN, MERGEABLE_POLLS (default 8), MERGEABLE_POLL_SECONDS (default 5).

# pr_merge_state <pr>: "<mergeable> <mergeStateStatus> <head sha>", each UNKNOWN when GitHub never
# settled or could not be read. The head is read in the same call, so all three describe one commit.
pr_merge_state() {
  local pr="$1" answer mergeable state try
  answer="UNKNOWN UNKNOWN UNKNOWN"
  for ((try = 1; try <= ${MERGEABLE_POLLS:-8}; try++)); do
    answer="$(gh pr view "$pr" --repo "$REPO" --json mergeable,mergeStateStatus,headRefOid \
      --jq '"\(.mergeable // "UNKNOWN") \(.mergeStateStatus // "UNKNOWN") \(.headRefOid // "UNKNOWN")"' 2>/dev/null | tr -d '\r')" ||
      answer=""
    [ -n "$answer" ] || answer="UNKNOWN UNKNOWN UNKNOWN"
    read -r mergeable state _ <<<"$answer"
    [ "$mergeable" = UNKNOWN ] || [ "$state" = UNKNOWN ] || break
    [ "$try" -eq "${MERGEABLE_POLLS:-8}" ] || sleep "${MERGEABLE_POLL_SECONDS:-5}"
  done
  echo "$answer"
}

# merge_conflict <mergeable> <mergeStateStatus>: true when GitHub says CONFLICTING or the merge
# state is DIRTY, which is GitHub's word for the same thing seen from the merge box.
merge_conflict() {
  [ "$1" = CONFLICTING ] || [ "$2" = DIRTY ]
}

# mergeable_state <pr>: MERGEABLE, CONFLICTING or UNKNOWN, by merge_conflict.
mergeable_state() {
  local mergeable state
  read -r mergeable state _ <<<"$(pr_merge_state "$1")"
  if merge_conflict "$mergeable" "$state"; then
    echo CONFLICTING
  else
    echo "$mergeable"
  fi
}
