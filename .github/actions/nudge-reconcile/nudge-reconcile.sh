#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/nudge-reconcile/nudge-reconcile.sh. Profile digest: 2f3aa67d1219. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Start the reconcile belt from any router run when none has started for STALE_MINUTES (FR-138).
#
# The belt is the loop's only level-triggered recovery: orphaned implement work, pull requests
# with no gate, due retries, stale reservations. Its schedule asks for a run every hour, and
# GitHub delivered about three a day (loopscope, 22-23/11/2026: the hourly and the ten-minute
# crons alike), so in practice it ran only when a worker finished and started it. Every router
# run is a chance to look: a label, a comment, a CI run finishing, a pull request opening. This
# asks whether a belt has started recently, and starts one if not. It never starts a second:
# one waiting or running is enough, and the belt's concurrency group holds the rest.
#
# Reads: REPO, GH_TOKEN, DEFAULT_BRANCH, RECONCILE_CRON (the belt's schedule, empty when it is
#        off), STALE_MINUTES (default 30); NOW (epoch seconds) for tests.
# Writes outcome= and reason= to GITHUB_OUTPUT, for the job's outcome line (FR-173): it runs on
# almost every router run, and wrote none, so a day's outcome lines undercounted the runs.
set -euo pipefail

out="${GITHUB_OUTPUT:-/dev/null}"
finish() {
  printf 'outcome=%s\nreason=%s\n' "$1" "$2" >>"$out"
  echo "$3"
  exit 0
}

now="${NOW:-$(date -u +%s)}"
stale="${STALE_MINUTES:-30}"
title="dispatch: reconcile-bot-pr-runs"
# A belt the schedule started is named for its cron, and counts the same as a dispatched one: the
# first version counted dispatched belts only, so it started a second belt minutes after a
# scheduled one (loopscope, 24/11/2026 00:56).
scheduled="schedule ${RECONCILE_CRON:-}"
[ -n "${RECONCILE_CRON:-}" ] || scheduled="$title"

# The newest belt's status and start, whatever started it and whatever its state.
latest="$(gh api "repos/$REPO/actions/workflows/work-router.yml/runs?per_page=100" \
  --jq "[.workflow_runs[] | select(.display_title == \"$title\" or .display_title == \"$scheduled\")][0] // empty | [.status, .created_at] | @tsv" 2>/dev/null || true)"

if [ -n "$latest" ]; then
  IFS=$'\t' read -r status created <<<"$latest"
  if [ "$status" != completed ]; then
    finish no-action belt-recent "A reconcile belt is already $status; nothing to start."
  fi
  age=$(( (now - $(date -u -d "$created" +%s)) / 60 ))
  if [ "$age" -lt "$stale" ]; then
    finish no-action belt-recent "The last reconcile belt started ${age}m ago (under ${stale}m); nothing to start."
  fi
  echo "The last reconcile belt started ${age}m ago; starting one."
else
  echo "No reconcile belt on record; starting one."
fi

if gh api "repos/$REPO/actions/workflows/work-router.yml/dispatches" --method POST \
  -f ref="$DEFAULT_BRANCH" -f "inputs[operation]=reconcile-bot-pr-runs" >/dev/null; then
  finish acted dispatched "Started a reconcile belt."
fi
# Not red: the job never fails the router run, and the outcome line already says it failed.
finish failed dispatch-refused "Could not start the reconcile belt; the next router run will try again."
