#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/stages/stage-merge/promotion-superseded.sh. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Was a promotion that closed unmerged already stale? Writes `superseded=true|false`.
#
# A closed promotion holds the issues it carried: a person refusing a change means it. But closing a
# snapshot the stage below has moved past is not a refusal: a newer promotion carries the same
# issues anyway. a served repository's #512 (30/11/2026), a 25/11 snapshot closed as superseded, held all 13 of
# its issues and froze the stage until a person removed them by hand (board LIVE-01). Stale means
# the source stage has commits the snapshot does not. Anything unreadable is not stale: the hold
# stays, as before.
#
# Inputs: REPO, GH_TOKEN, PR, BASE (the stage the promotion targeted), STAGES (comma-separated, in
# order), GITHUB_OUTPUT.
set -euo pipefail
out="${GITHUB_OUTPUT:-/dev/stdout}"
no() { echo "superseded=false" >>"$out"; [ -z "${1:-}" ] || echo "$1"; exit 0; }

IFS=',' read -r -a stages <<<"${STAGES:-}"
source=""
for index in "${!stages[@]}"; do
  if [ "${stages[$index]}" = "${BASE:-}" ] && [ "$index" -gt 0 ]; then source="${stages[$((index - 1))]}"; fi
done
[ -n "$source" ] || no "No stage below ${BASE:-?}: not a superseded snapshot."

head="$(gh api "repos/$REPO/pulls/$PR" --jq '.head.sha' 2>/dev/null)" || no "PR #$PR could not be read; the hold stays."
ahead="$(gh api "repos/$REPO/compare/${head}...${source}" --jq '.ahead_by' 2>/dev/null)" || no "Could not compare #$PR with $source; the hold stays."
case "$ahead" in '' | *[!0-9]*) no "Unreadable comparison; the hold stays." ;; esac

if [ "$ahead" -gt 0 ]; then
  echo "superseded=true" >>"$out"
  echo "PR #$PR's snapshot is $ahead commit(s) behind $source: a newer promotion carries its issues, so nothing is held."
else
  no "PR #$PR's snapshot is $source as it stands: closing it is a decision about the change, which stays held."
fi
