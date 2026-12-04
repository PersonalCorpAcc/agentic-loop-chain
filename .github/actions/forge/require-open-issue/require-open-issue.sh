#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/forge/require-open-issue/require-open-issue.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Is the issue still open? (feature 009 FR-018) A queued run starts long after it was dispatched,
# and the issue can be closed in between; without this a closed issue starts a model, burns a run
# and writes to an issue nobody is reading. One rule for every worker: implement's eligibility,
# refine's and triage's reservation.
#
# A worker that must leave work already under way alone also names what claims an issue
# (007 T226): CLAIM_LABELS, labels a person applies to start work (one per line), and CLAIM_MARKER,
# the comment marker that links the issue's pull request. An open issue carrying either is not
# open to that worker. Triage is the one that asks: on an eval repository it blocked and closed an
# issue a person had labelled `implement`, and closed two whose pull requests were already open.
#
# Read three times before it counts as unreadable, and unreadable is not open: a run that cannot
# tell does not start (FR-150).
#
# Environment: GH_TOKEN, ISSUE_NUMBER, REPO (default GITHUB_REPOSITORY); CLAIM_LABELS and
# CLAIM_MARKER (optional); RETRY_SECONDS for tests.
# Outputs: open (true or false), state (OPEN, CLOSED or unreadable), and with a claim asked,
# claimed (what claims it, or empty).

set -euo pipefail
repo="${REPO:-${GITHUB_REPOSITORY:-}}"
out="${GITHUB_OUTPUT:-/dev/stdout}"
claim_labels="${CLAIM_LABELS:-}"
claim_marker="${CLAIM_MARKER:-}"
asks_claim=false
if [ -n "${claim_labels//[[:space:]]/}" ] || [ -n "$claim_marker" ]; then
  asks_claim=true
fi

read_issue() {
  if [ "$asks_claim" = "true" ]; then
    gh issue view "$ISSUE_NUMBER" --repo "$repo" --json state,labels,comments
  else
    gh issue view "$ISSUE_NUMBER" --repo "$repo" --json state --jq '.state'
  fi
}

state=""
issue=""
for attempt in 1 2 3; do
  if issue="$(read_issue 2>/dev/null)" && [ -n "$issue" ]; then
    if [ "$asks_claim" = "true" ]; then
      state="$(jq -r '.state // empty' <<<"$issue" 2>/dev/null || true)"
    else
      state="$issue"
    fi
    [ -n "$state" ] && break
  fi
  state=""
  [ "$attempt" -lt 3 ] && sleep "${RETRY_SECONDS:-5}"
done

claimed=""
case "$state" in
  OPEN)
    open=true
    if [ "$asks_claim" = "true" ]; then
      claimed="$(jq -r --arg labels "$claim_labels" --arg marker "$claim_marker" '
        ($labels | split("\n") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))) as $want
        | ([.labels[]?.name] | map(select(. as $name | $want | index($name))) | first) as $label
        | if $label != null then "the \($label) label"
          elif $marker != "" and ([.comments[]?.body // "" | contains($marker)] | any) then "a linked pull request"
          else "" end' <<<"$issue")"
      if [ -n "$claimed" ]; then
        open=false
        echo "::notice::Issue #${ISSUE_NUMBER} is already claimed for work (${claimed}); this worker leaves it alone."
      fi
    fi
    ;;
  CLOSED)
    open=false
    echo "::notice::Issue #${ISSUE_NUMBER} is closed; no agent is started on it."
    ;;
  *)
    open=false
    state=unreadable
    if [ "$asks_claim" = "true" ]; then
      claimed="unreadable"
    fi
    echo "::warning::Issue #${ISSUE_NUMBER}'s state could not be read three times; no agent is started on it."
    ;;
esac
{
  echo "open=$open"
  echo "state=$state"
  if [ "$asks_claim" = "true" ]; then
    echo "claimed=$claimed"
  fi
} >>"$out"
