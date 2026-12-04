#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/forge/reserve-issue/reserve-issue.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Reserve an issue for the bot before an agent starts (deep review R5): the working label, any
# route label, and the human-needed label off, in that order. Labels describe state, not locking
# (the router's concurrency is the lock), and the working and human-needed labels must never coexist.
#
# The working label goes on with WORKING_TOKEN, the workflow's own token in a worker: a label the
# App adds raises a labeled event, and the router routes the working label straight back into the
# worker already running, which then does the work twice. Everything else uses TOKEN, the App's.
#
# Every write fails the step but one: removing a label the issue does not carry, which is the
# ordinary case and the forge answers with 404.
#
# Environment: TOKEN, WORKING_TOKEN, ISSUE_NUMBER, WORKING_LABEL; REVIEW_LABEL and LABELS (one per
# line or comma separated) may be empty; REPO (default GITHUB_REPOSITORY).

set -euo pipefail
repo="${REPO:-${GITHUB_REPOSITORY:-}}"
issue="${ISSUE_NUMBER:?ISSUE_NUMBER is required}"
case "$issue" in '' | *[!0-9]*) echo "::error::reserve-issue: issue number '${issue}' is not a number" >&2; exit 1 ;; esac
: "${WORKING_LABEL:?WORKING_LABEL is required}"

add_label() { # token label
  GH_TOKEN="$1" gh api -X POST "repos/${repo}/issues/${issue}/labels" -f "labels[]=$2" --silent
  echo "Added ${2} to #${issue}."
}

add_label "${WORKING_TOKEN:-$TOKEN}" "$WORKING_LABEL"

while IFS= read -r label; do
  label="$(printf '%s' "$label" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')"
  [ -n "$label" ] || continue
  add_label "$TOKEN" "$label"
done < <(printf '%s\n' "${LABELS:-}" | tr ',' '\n')

if [ -n "${REVIEW_LABEL:-}" ]; then
  encoded="$(jq -rn --arg label "$REVIEW_LABEL" '$label | @uri')"
  if err="$(GH_TOKEN="$TOKEN" gh api -X DELETE "repos/${repo}/issues/${issue}/labels/${encoded}" --silent 2>&1)"; then
    echo "Removed ${REVIEW_LABEL} from #${issue}."
  else
    case "$err" in
      *"HTTP 404"*) echo "#${issue} does not carry ${REVIEW_LABEL}." ;;
      *) echo "::error::reserve-issue: could not remove ${REVIEW_LABEL} from #${issue}: ${err}" >&2; exit 1 ;;
    esac
  fi
fi
