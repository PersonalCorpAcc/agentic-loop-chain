#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/refine/label-estimates/label-estimates.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Turn the estimate refine wrote into each body into an `sp-N` label: the parent always, and
# under a split every child too. Estimates become labels here rather than in the agent, because
# labels are workflow-owned state.
#
# The estimate is read from the `<!-- estimate: N -->` marker, or failing that from the
# readable `**Estimate:** N` line. Only Fibonacci points up to 21 are labels; anything else is
# a warning and no label. A previous `sp-*` label is removed, because a re-refine re-estimates.
#
# Environment: GH_TOKEN, REPO, PARENT (the refined issue), OUTCOME (`complete` or `split`).

set -euo pipefail
# The App as gh names an issue's author: app/<slug>, without the [bot] suffix.
loop_app="${BOT_LOGIN:-}"; loop_app="app/${loop_app%\[bot\]}"

# The profile's scheme (001 FR-050, 007 FR-171): off, no label; on, its scale and its prefix.
if [ "${ESTIMATION_ENABLED:-false}" != true ]; then
  echo "Estimation is off in this repository's profile; no estimate labels."
  exit 0
fi
: "${ESTIMATION_SCALE:?label-estimates: ESTIMATION_SCALE is required when estimation is on}"
: "${ESTIMATION_LABEL_PREFIX:?label-estimates: ESTIMATION_LABEL_PREFIX is required when estimation is on}"

label_one() {
  local issue="$1"
  local body points
  body=$(gh issue view "$issue" --repo "$REPO" --json body --jq '.body // ""')
  points=$(printf '%s' "$body" | grep -oE '<!-- estimate: [0-9]+ -->' | awk 'NR <= 1' | grep -oE '[0-9]+' || true)
  # The agent writes the readable line every time and the HTML marker only sometimes, so read
  # the line too rather than leaving the issue with no estimate label at all.
  [ -n "$points" ] || points=$(printf '%s' "$body" | grep -oiE '\*\*estimate:\*\*[[:space:]]*[0-9]+' | awk 'NR <= 1' | grep -oE '[0-9]+' || true)
  if [ -z "$points" ]; then
    echo "::warning::#$issue carries no estimate marker; no points label applied."
    return 0
  fi
  case " $ESTIMATION_SCALE " in
    *" $points "*) ;;
    *) echo "::warning::#$issue estimate '$points' is not on the scale ($ESTIMATION_SCALE); skipping."; return 0 ;;
  esac
  # A re-refine re-estimates, so the previous value must not linger beside the new one.
  for old in $(gh issue view "$issue" --repo "$REPO" --json labels --jq ".labels[].name | select(startswith(\"${ESTIMATION_LABEL_PREFIX}\"))"); do
    [ "$old" = "${ESTIMATION_LABEL_PREFIX}${points}" ] || gh issue edit "$issue" --repo "$REPO" --remove-label "$old" >/dev/null
  done
  gh label create "${ESTIMATION_LABEL_PREFIX}${points}" --repo "$REPO" --color BFD4F2 \
    --description "Estimate: $points" >/dev/null 2>&1 || true
  gh issue edit "$issue" --repo "$REPO" --add-label "${ESTIMATION_LABEL_PREFIX}${points}" >/dev/null
  echo "#$issue estimated at $points point(s)"
}

label_one "$PARENT"

# safe_outputs links every child as a sub-issue of the parent, and the tool writes that link
# rather than the agent, so it is there even when the body marker the agent was asked for is
# missing, which is the usual case. The marker search stays as a fallback.
# The fallback trusts only children this loop created: refine's safe outputs (the workflow token)
# or the App (007 FR-002, T093). Anyone can type a split-parent marker into an issue.
list_children() {
  local found
  found=$(gh api "repos/$REPO/issues/$PARENT/sub_issues" --jq '.[].number' 2>/dev/null || true)
  if [ -z "$found" ]; then
    found=$(gh issue list --repo "$REPO" --state open --limit 50 \
      --search "\"<!-- split-parent: ${PARENT} -->\" in:body" --json number,author       --jq ".[] | select(.author.login == \"app/github-actions\" or .author.login == \"${loop_app}\") | .number" || true)
  fi
  printf '%s\n' "$found"
}

if [ "$OUTCOME" = "split" ]; then
  for child in $(list_children); do
    [ "$child" = "$PARENT" ] && continue
    label_one "$child"
  done
fi
