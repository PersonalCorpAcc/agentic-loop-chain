#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/stages/base-churn/notify-base-churn.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Tells the author of base churn which open agent pull requests it invalidated (feature 001
# T236). On 18/09/2026 `dev` was rebuilt under three working agents in one afternoon -- a stack
# change, a bootstrap carry, a policy change -- and #22, #32 and #37 all went DIRTY. The loop
# behaved correctly: a conflict is re-gated, and under `conflictResolution: human` it is a
# person's. What was missing was a sentence: nothing told the person who pushed that they had
# just invalidated three open changes.
#
# The router runs this when CI completes on a push to a stage branch by a person (the `base-churn`
# route; the loop's own merges are re-gated by the conflict sweep and told nothing). It lists the
# open agent pull requests against that branch that now conflict and posts one comment on the
# merged pull request the pushed commit came from, or on the commit when there is none. The
# comment carries `<!-- base-churn: <sha> -->`, and a push that already has one is told nothing
# again, so a re-run of CI does not post twice.
#
# Reads:
#   REPO       owner/name
#   GH_TOKEN   the App token: the comment is the App's, so the marker is one only the App writes
#   BRANCH     the stage branch that was pushed
#   SHA        the pushed commit
#   BOT_LOGIN  the App's login, whose comments count as an earlier notice
# Writes outcome=, reason= and subject= to GITHUB_OUTPUT.
set -euo pipefail

: "${REPO:?}" "${BRANCH:?}" "${SHA:?}"
out="${GITHUB_OUTPUT:-/dev/null}"
here="$(dirname "${BASH_SOURCE[0]}")"

# mergeable_state: the poll that waits out GitHub's lazy UNKNOWN, shared with both sweeps.
# shellcheck source=SCRIPTDIR/../../lib/gate-dispatch/gate-dispatch.sh
. "${here}/../../lib/gate-dispatch/gate-dispatch.sh"
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
. "${here}/../../lib/markers/markers.sh"

finish() {
  printf 'outcome=%s\nreason=%s\nsubject=%s\n' "$1" "$2" "${3:--}" >>"$out"
  echo "$4"
  exit 0
}

# The open, non-draft agent pull requests aimed at the branch that moved, from this repository.
# The branch comes through the environment, so a branch name cannot close the jq quoting.
export BRANCH REPO SHA
candidates="$(gh api --paginate "repos/${REPO}/pulls?state=open&per_page=100" \
  --jq '.[] | select(.user.type == "Bot" and .draft == false and .base.ref == env.BRANCH and (.head.repo.full_name // "") == env.REPO) | [.number, .title] | @tsv')"

conflicted=()
while IFS=$'\t' read -r number title; do
  [ -n "${number:-}" ] || continue
  # One pull request's unreadable state is a warning, not the end of the list (FR-134).
  state="$(mergeable_state "$number" || echo UNKNOWN)"
  if [ "$state" = "CONFLICTING" ]; then
    conflicted+=("- #${number} ${title}")
  elif [ "$state" = "UNKNOWN" ]; then
    echo "::warning::PR #${number}'s mergeability did not settle; it is left out of the notice."
  fi
done <<<"$candidates"

short="${SHA:0:7}"
if [ "${#conflicted[@]}" -eq 0 ]; then
  finish no-action no-churn "" "The push of ${short} to ${BRANCH} left no open agent pull request conflicting."
fi

# Where the author will read it: the merged pull request the commit came from, else the commit.
merged="$(gh api "repos/${REPO}/commits/${SHA}/pulls" \
  --jq '[.[] | select(.merged_at != null and .base.ref == env.BRANCH)] | .[0].number // empty' 2>/dev/null || true)"
if [ -n "$merged" ]; then
  list="repos/${REPO}/issues/${merged}/comments"
  subject="#${merged}"
else
  list="repos/${REPO}/commits/${SHA}/comments"
  subject="${short}"
fi

# Deduplicated on the forge, not in memory: a CI re-run on the same push asks again, and only
# the App's own comment counts, so a marker somebody types cannot silence the notice.
export BOT_LOGIN="${BOT_LOGIN:-}"
already="$(gh api --paginate "$list" \
  --jq "${MARKERS_JQ} [.[] | select((.user.login // \"\") == env.BOT_LOGIN or (.user.login // \"\") == \"github-actions[bot]\") | .body | marker_has(\"base-churn\"; env.SHA)] | any" \
  2>/dev/null || echo false)"
if grep -q true <<<"$already"; then
  finish no-action churn-already-reported "$subject" "The push of ${short} to ${BRANCH} has already been told what it invalidated (${subject})."
fi

count="${#conflicted[@]}"
noun="pull requests"; [ "$count" -eq 1 ] && noun="pull request"
body="$(marker_line base-churn "$SHA")
This push to \`${BRANCH}\` (${short}) left ${count} open agent ${noun} conflicting with it:

$(printf '%s\n' "${conflicted[@]}")

Each must have its conflict resolved before it can merge. The merge gate picks them up on its next sweep: it resolves the conflict itself, or hands the pull request to a person where this repository resolves conflicts by hand. If this push rebuilt \`${BRANCH}\` on purpose, saying so on those pull requests saves their reviewers working out why they stopped."

if [ -n "$merged" ]; then
  gh api -X POST "repos/${REPO}/issues/${merged}/comments" -f body="$body" >/dev/null
else
  gh api -X POST "repos/${REPO}/commits/${SHA}/comments" -f body="$body" >/dev/null
fi
finish acted churn-reported "$subject" "Told ${subject} that the push of ${short} to ${BRANCH} conflicts ${count} open agent ${noun}."
