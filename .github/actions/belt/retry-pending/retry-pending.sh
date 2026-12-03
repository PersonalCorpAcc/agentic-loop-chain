#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/retry-pending/retry-pending.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Re-dispatch refine and implement runs that ended for a reason that passes (feature 007,
# FR-113). The hourly belt runs this.
#
# A worker whose run ends without an outcome for a transient reason -- the repository's daily
# AI-credit allowance, or a provider outage short enough to look like one -- keeps its route
# label and says so with a marked comment:
#
#   <!-- agent-retry-pending: <route> <credits|outage> -->
#
# and nothing else ever looked at it. Only label events start these routes, so the issue sat
# with a comment promising a retry that never came (incident I-05). This is the "later" in that comment.
#
# An issue is retried when, and only when:
#   - it is open, carries the route's label, and carries none of the working, review or hold
#     labels (a run holds it, a person has it, or a person stopped it);
#   - its newest comment is that marker, so anything since -- an outcome, a person -- stops it;
#   - the marker is at least RETRY_AFTER_MINUTES old;
#   - no router run for the issue is in flight.
# Outage retries are capped at RETRY_ATTEMPTS, after which the issue goes to a person with one
# marked comment saying so (which, being newer than the marker, ends the retries). A credits
# marker is not counted: no agent ran, nothing was spent, and the day's allowance resets on its
# own. A configuration marker (the run's setup failed before any agent) is not counted either,
# and waits CONFIG_RETRY_HOURS rather than the minutes window (009 FR-011).
#
# The slow lane (009 FR-011): an issue handed to a person because its outage budget ran out, with
# nothing said since, is tried once more every SLOW_RETRY_DAYS, at most SLOW_RETRIES_PER_SWEEP a
# sweep; 0 turns it off. A longer outage than the retry window outlasted the budget, and that
# should not be permanent. Anything a person says after the hand-over ends it.
#
# Every wait is measured from the marker's own time, never by counting sweeps, so a late, missed or
# doubled sweep changes nothing.
#
# Reads: REPO, GH_TOKEN, DEFAULT_BRANCH, WORKING_LABEL, REVIEW_LABEL, HOLD_LABEL,
#        RETRY_AFTER_MINUTES, RETRY_ATTEMPTS, CONFIG_RETRY_HOURS, SLOW_RETRY_DAYS,
#        SLOW_RETRIES_PER_SWEEP; NOW (epoch seconds) for tests.
set -euo pipefail

# shellcheck source=SCRIPTDIR/../../lib/loop-rules/loop-rules.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/loop-rules/loop-rules.sh"
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"
# shellcheck source=SCRIPTDIR/../../lib/router-dispatch/router-dispatch.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/router-dispatch/router-dispatch.sh"

now="${NOW:-$(date -u +%s)}"

retry_route() {
  local route="$1" issue newest at body age outages
  gh issue list --repo "$REPO" --label "$route" --state open --limit 100 --json number,labels \
    --jq ".[] | select([.labels[].name] | (index(\"${WORKING_LABEL}\") or index(\"${REVIEW_LABEL}\") or index(\"${HOLD_LABEL}\")) | not) | .number" |
    while IFS= read -r issue; do
      case "$issue" in '' | *[!0-9]*) continue ;; esac

      # Comments come oldest first, page by page, so the last line is the newest.
      newest="$(gh api "repos/$REPO/issues/$issue/comments?per_page=100" --paginate \
        --jq '.[] | [.created_at, .body] | @json' 2>/dev/null | tail -n 1 || true)"
      [ -n "$newest" ] || continue
      body="$(jq -r '.[1]' <<<"$newest")"
      lane="$(marker_values agent-retry-pending <<<"$body" | sed -n "s/^${route} //p" | tail -n 1)"
      [ -n "$lane" ] || continue

      at="$(jq -r '.[0]' <<<"$newest")"
      age=$(( (now - $(date -u -d "$at" +%s)) / 60 ))
      wait_minutes="$RETRY_AFTER_MINUTES"
      [ "$lane" != configuration ] || wait_minutes=$(( ${CONFIG_RETRY_HOURS:-24} * 60 ))
      if [ "$age" -lt "$wait_minutes" ]; then
        echo "#$issue: ${route} retry pending, ${age}m of ${wait_minutes}m waited."
        continue
      fi

      outages="$(gh api "repos/$REPO/issues/$issue/comments?per_page=100" --paginate \
        --jq "${MARKERS_JQ} .[] | select(.body | marker_has(\"agent-retry-pending\"; \"${route} outage\")) | .id" 2>/dev/null | grep -c . || true)"
      if [ "${outages:-0}" -ge "$RETRY_ATTEMPTS" ]; then
        echo "#$issue: ${route} ended without an outcome ${outages} times; handing it to a person."
        gh issue edit "$issue" --repo "$REPO" --add-label "$REVIEW_LABEL" >/dev/null 2>&1 ||
          echo "::warning::#${issue}: could not add ${REVIEW_LABEL}; it is not handed to a person."
        gh issue comment "$issue" --repo "$REPO" --body "<!-- agent-retry-exhausted: ${route} -->
Automated ${route} ended without an outcome ${outages} times in a row, each time for a reason that passes, so it is no longer retried at once. The issue now carries \`${REVIEW_LABEL}\`; remove it and re-add \`${route}\` to try again. Unless somebody says something here first, it is tried once more every ${SLOW_RETRY_DAYS:-7} days." >/dev/null 2>&1 || true
        continue
      fi
      if run_in_flight any "$issue"; then
        echo "#$issue: a run for it is already in flight."
        continue
      fi

      echo "#$issue: retrying ${route} (${outages} outage retr$([ "${outages:-0}" -eq 1 ] && echo y || echo ies) so far)."
      dispatch_route "$route" "issue-number=${issue}" ||
        echo "::warning::Could not retry ${route} on #${issue}; the next sweep will try again."
    done
}

# The slow lane: once a budget is spent, one more try every SLOW_RETRY_DAYS.
slow_lane() {
  local route="$1" issue newest at body age
  local slow_days="${SLOW_RETRY_DAYS:-7}" slow_per_sweep="${SLOW_RETRIES_PER_SWEEP:-3}"
  [ "$slow_days" -gt 0 ] && [ "$slow_per_sweep" -gt 0 ] || return 0
  # Process substitution, not a pipe: the count of slow retries must outlive the loop.
    while IFS= read -r issue; do
      case "$issue" in '' | *[!0-9]*) continue ;; esac
      [ "$slow_started" -lt "$slow_per_sweep" ] || { echo "Slow lane: ${slow_per_sweep} started this sweep; the rest wait for the next."; return 0; }
      newest="$(gh api "repos/$REPO/issues/$issue/comments?per_page=100" --paginate \
        --jq '.[] | [.created_at, .body] | @json' 2>/dev/null | tail -n 1 || true)"
      [ -n "$newest" ] || continue
      body="$(jq -r '.[1]' <<<"$newest")"
      marker_has agent-retry-exhausted "$route" <<<"$body" || continue
      at="$(jq -r '.[0]' <<<"$newest")"
      age=$(( (now - $(date -u -d "$at" +%s)) / 86400 ))
      if [ "$age" -lt "$slow_days" ]; then
        echo "#$issue: ${route} budget spent; slow retry in $(( slow_days - age )) day(s)."
        continue
      fi
      if run_in_flight any "$issue"; then
        echo "#$issue: a run for it is already in flight."
        continue
      fi
      echo "#$issue: slow retry of ${route} after ${age} day(s)."
      gh issue edit "$issue" --repo "$REPO" --remove-label "$REVIEW_LABEL" >/dev/null 2>&1 ||
        echo "::warning::#${issue}: could not remove ${REVIEW_LABEL} for the slow retry."
      gh issue comment "$issue" --repo "$REPO" --body "<!-- agent-retry-slow: ${route} -->
Trying \`${route}\` again: its retries ran out ${age} days ago, for reasons that pass, and nobody has said anything since." >/dev/null 2>&1 || true
      dispatch_route "$route" "issue-number=${issue}" ||
        echo "::warning::Could not slow-retry ${route} on #${issue}; the next sweep will try again."
      slow_started=$((slow_started + 1))
    done < <(gh issue list --repo "$REPO" --label "$route" --label "$REVIEW_LABEL" --state open --limit 100 --json number,labels \
    --jq ".[] | select([.labels[].name] | (index(\"${WORKING_LABEL}\") or index(\"${HOLD_LABEL}\")) | not) | .number")
}

retry_route refine
retry_route implement
slow_started=0
slow_lane refine
slow_lane implement
