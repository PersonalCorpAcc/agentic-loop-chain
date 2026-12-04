#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/sweeps/release-stale-reservations.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The belt's stale reservation sweep (moved out of the router's inline script, FR-174).
#
# Labelling ten issues at once labels all ten immediately, because the router's authorize-work job is keyed per
# issue, while the implement concurrency group lets only as many run at a time as the profile
# allows. A queued run that is cancelled therefore leaves its issue carrying bot-working with no
# run and no pull request: parked, invisible, and not re-triggerable, because classify refuses an
# issue that is already reserved.
#
# This clears a reservation, so both gates have to be right. Two were not.
#
# The pull request gate searched bodies for `closes #N`. This loop stopped writing closing keywords
# when the issue link became an App-authored comment (FR-030, T104, T114), so it matched nothing for
# any issue and always answered "no pull request". The gate was therefore off, and the only thing
# standing between a live change and a cleared reservation was the run gate beside it. It now reads
# the App's own record, through the same script `resolve-change-linkage` uses, so the two cannot
# drift.
#
# The run gate matched `#N` anywhere in a run title, which is every route: a live triage or
# merge-gate run for the issue kept an abandoned implement reservation alive. It now counts
# implement runs only, by the two shapes an implement run name takes, anchored to the end of the
# title -- the same rule the duplicate guard uses. A pre-filter like the others (decision D4): the
# linkage record above is what decides, and a live implement run only defers the sweep to its next
# pass.
#
# Reads: REPO, GH_TOKEN, WORKING_LABEL, BOT_LOGIN.
set -euo pipefail

here="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=SCRIPTDIR/../../lib/loop-rules/loop-rules.sh
source "$here/../../lib/loop-rules/loop-rules.sh"

gh issue list --repo "$REPO" --label "$WORKING_LABEL" --state open --limit 100 \
  --json number --jq '.[].number' |
  while IFS= read -r issue; do
    [ -n "$issue" ] || continue

    live=$(gh api "repos/$REPO/actions/runs?per_page=100" \
      --jq "[.workflow_runs[]
        | select(.status == \"queued\" or .status == \"in_progress\" or .status == \"pending\" or .status == \"waiting\")
        | $(run_title_filter implement "$issue")
      ] | length" 2>/dev/null || echo 1)
    [ "${live:-1}" -eq 0 ] || continue

    # GITHUB_OUTPUT is set inside a step and the script appends there when it is,
    # so it has to be pointed at stdout to be read here. Otherwise this captures
    # nothing and quietly writes three keys into the job's own outputs.
    # A failed lookup keeps the reservation: it is only cleared on an answer (FR-134).
    if ! linked_pr=$(GITHUB_OUTPUT=/dev/stdout GH_TOKEN="$GH_TOKEN" REPO="$REPO" ISSUE_NUMBER="$issue" \
      BOT_LOGIN="$BOT_LOGIN" \
      bash "$here/../../tracking/resolve-change-linkage/resolve-change-linkage.sh" 2>/dev/null |
      sed -n 's/^pr=//p' | awk 'NR <= 1'); then
      echo "::warning::Could not read #$issue's linkage; keeping its reservation until the next sweep."
      continue
    fi
    if [ -n "${linked_pr:-}" ]; then
      state=$(gh pr view "$linked_pr" --repo "$REPO" --json state --jq .state 2>/dev/null || echo UNKNOWN)
      # UNKNOWN as well as OPEN: a reservation is only cleared on an answer, never on
      # a failed lookup. The cost of keeping one is a delay; the cost of clearing a
      # live one is a second agent on work that is already done.
      [ "$state" = "MERGED" ] || [ "$state" = "CLOSED" ] || continue
    fi

    echo "Clearing a stale $WORKING_LABEL reservation on #$issue: no worker run, no open pull request."
    gh issue edit "$issue" --repo "$REPO" --remove-label "$WORKING_LABEL" >/dev/null ||
      echo "::warning::Could not clear $WORKING_LABEL on #$issue; the next sweep will try again."
  done
