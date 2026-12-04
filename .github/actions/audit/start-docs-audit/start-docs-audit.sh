#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/audit/start-docs-audit/start-docs-audit.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Start the documentation audit from the belt once it is due (feature 009 FR-028).
#
# No schedule: GitHub delivers a repository's schedules sparsely and late, so the audit's clock
# is a timestamp the belt compares on every run. It is due when neither a documentation report
# nor a docs-audit run has been created in the last EVERY_DAYS days. Both are read because a
# clean audit files nothing: counting reports alone would start one on every belt run once the
# last report aged. A late, missed or doubled belt changes nothing; the timestamps decide.
#
# Reads: REPO, GH_TOKEN, DEFAULT_BRANCH, EVERY_DAYS (0 or empty is off), REPORT_LABEL;
#        NOW (epoch seconds) for tests.
# Writes outcome= and reason= to GITHUB_OUTPUT for the job's outcome line. Never fails the run.
set -euo pipefail
# shellcheck source=SCRIPTDIR/../../lib/router-dispatch/router-dispatch.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/router-dispatch/router-dispatch.sh"

out="${GITHUB_OUTPUT:-/dev/null}"
finish() {
  printf 'outcome=%s\nreason=%s\n' "$1" "$2" >>"$out"
  echo "$3"
  exit 0
}

every="${EVERY_DAYS:-0}"
case "$every" in '' | *[!0-9]*) every=0 ;; esac
[ "$every" -gt 0 ] || finish no-action docs-audit-not-due "docsAudit.everyDays is 0: the documentation audit is off."

now="${NOW:-$(date -u +%s)}"
since="$(date -u -d "@$((now - every * 86400))" +%Y-%m-%dT%H:%M:%SZ)"
title="dispatch: docs-audit"

# The newest documentation report, open or closed.
report="$(gh api "repos/$REPO/issues?state=all&labels=${REPORT_LABEL:-docs-audit}&sort=created&direction=desc&per_page=1" \
  --jq '.[0].created_at // empty' 2>/dev/null || true)"
if [ -n "$report" ] && [[ "$report" > "$since" || "$report" == "$since" ]]; then
  finish no-action docs-audit-not-due "The last documentation report was filed at ${report}, within ${every} days; not due."
fi

# Any docs-audit run in the window, whatever its state: a clean run files nothing.
runs="$(gh api --paginate "repos/$REPO/actions/workflows/work-router.yml/runs?event=workflow_dispatch&created=%3E%3D${since}&per_page=100" \
  --jq ".workflow_runs[] | select(.display_title == \"$title\") | .created_at" 2>/dev/null || true)"
if [ -n "$runs" ]; then
  finish no-action docs-audit-not-due "A documentation audit started at $(printf '%s\n' "$runs" | awk 'NR <= 1'), within ${every} days; not due."
fi

if dispatch_route docs-audit "trigger-kind=scheduled"; then
  finish acted dispatched "No documentation report or audit since ${since}; started the documentation audit."
fi
finish failed dispatch-refused "Could not start the documentation audit; the next belt will try again."
