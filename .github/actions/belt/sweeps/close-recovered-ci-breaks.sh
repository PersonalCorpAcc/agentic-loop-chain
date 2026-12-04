#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/sweeps/close-recovered-ci-breaks.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The belt's sweep for CI breaks that are over: an open ci-break issue whose branch has passed CI
# since the run it was opened for. Nothing closed one before: the issue's own pull request closes
# it when it lands, but a break that ended another way -- a re-run that passed, another change that
# fixed it, a promotion a newer one replaced -- left the issue open and an agent working on a fix
# nobody needed (Software Factory Manager, 02/12/2026).
#
# "Green" is the question open-ci-fix-issue.sh asks before it opens one: the newest completed run
# of the same workflow, for the same branch and event, passed and is not the run that failed.
# Only the App's own issues, by the markers it writes (FR-172).
#
# Reads: REPO, GH_TOKEN, BOT_LOGIN. Prints one line per issue it closed.
set -euo pipefail
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"

MARKER="<!-- ci-break -->"
# GitHub's word for an issue closed because it is done (a variable, so the outcome-reason scan
# does not read it as one of the loop's reasons).
CLOSED_AS=completed

gh api "repos/${REPO}/issues?state=open&per_page=100" --paginate \
  --jq ".[] | select(.pull_request == null)
    | select((.user.login // \"\") == \"${BOT_LOGIN:-}\" or (.user.login // \"\") == \"github-actions[bot]\")
    | select((.body // \"\") | contains(\"${MARKER}\"))
    | [.number, ([(.body // \"\") | capture(\"<!-- ci-break-run: (?<run>[0-9]+) -->\")] | .[0].run // \"\"),
       ([(.body // \"\") | capture(\"<!-- ci-break-branch: (?<b>[^ >]+) -->\")] | .[0].b // \"\")] | @tsv" |
  while IFS=$'\t' read -r issue run_id stage; do
    # jq on a Windows runner ends its lines with a carriage return.
    stage="${stage%$'\r'}"
    run_id="${run_id%$'\r'}"
    [ -n "$issue" ] && [ -n "$run_id" ] || continue

    # The run the issue was opened for, re-read for its workflow, branch and event.
    if ! failed="$(gh api "repos/${REPO}/actions/runs/${run_id}" \
      --jq '[(.workflow_id | tostring), .head_branch // "", .event] | join("\u001f")' 2>/dev/null)"; then
      echo "::warning::Could not read run ${run_id} for #${issue}; leaving it open until the next sweep."
      continue
    fi
    IFS=$'\x1f' read -r workflow_id head_branch event <<<"${failed%$'\r'}"
    [ -n "$workflow_id" ] && [ -n "$head_branch" ] || continue

    newest_green() {
      local answer id conclusion url
      answer="$(gh api "repos/${REPO}/actions/workflows/${workflow_id}/runs?branch=$1&event=$2&status=completed&per_page=1" \
        --jq '.workflow_runs[0] | [.id, .conclusion, .html_url] | @tsv' 2>/dev/null || true)"
      IFS=$'\t' read -r id conclusion url <<<"${answer%$'\r'}"
      [ -n "${id:-}" ] && [ "$id" -gt "$run_id" ] && [ "$conclusion" = success ] || return 1
      printf '%s\t%s\n' "$id" "$url"
    }
    # Green again where it broke. Or, for a break seen on a pull request into a stage (a sync or a
    # promotion), green on the stage itself: nobody pushes to that pull request's branch again, so
    # its own newer run never comes (Software Factory Manager #605 and #606, 02/12/2026: open an
    # hour after dev and test were green).
    where="$head_branch"
    if ! green="$(newest_green "$head_branch" "$event")"; then
      if [ -z "$stage" ] || [ "$stage" = "$head_branch" ] || ! green="$(newest_green "$stage" push)"; then
        continue
      fi
      where="$stage"
    fi
    IFS=$'\t' read -r latest_id latest_url <<<"$green"
    head_branch="$where"

    gh api "repos/${REPO}/issues/${issue}/comments" \
      -f body="CI on \`${head_branch}\` passed in [run ${latest_id}](${latest_url}) after the break this issue was opened for (run ${run_id}), so there is nothing left to fix. Closing; reopen it if the branch breaks the same way again." >/dev/null
    gh api --method PATCH "repos/${REPO}/issues/${issue}" -f state=closed -f "state_reason=${CLOSED_AS}" >/dev/null
    echo "Closed #${issue}: CI on ${head_branch} passed in run ${latest_id}."

    # Its fix, when an agent opened one: the App's open pull request the issue names
    # (implement-pr) and that names the issue back (implement-issue). Left open, it waits for a
    # review of a fix nobody needs, and could still be merged (an eval repository,
    # 04/12/2026). Closed with the reason; its branch is kept.
    fixes="$(gh api "repos/${REPO}/issues/${issue}/comments?per_page=100" --paginate \
      --jq "${MARKERS_JQ} .[] | select((.user.login // \"\") == \"${BOT_LOGIN:-}\") | (.body // \"\") | marker_values(\"implement-pr\")" 2>/dev/null || true)"
    for pr in $fixes; do
      pr="${pr%$'\r'}"
      view="$(gh api "repos/${REPO}/pulls/${pr}" \
        --jq "${MARKERS_JQ} [.state, (.user.login // \"\"), ((.body // \"\") | marker_has(\"implement-issue\"; \"${issue}\"))] | @tsv" 2>/dev/null)" || continue
      IFS=$'\t' read -r pr_state pr_author pr_names <<<"${view%$'\r'}"
      [ "$pr_state" = open ] && [ "$pr_author" = "${BOT_LOGIN:-}" ] && [ "$pr_names" = true ] || continue
      gh api "repos/${REPO}/issues/${pr}/comments" \
        -f body="#${issue} is closed: CI on \`${head_branch}\` passed in [run ${latest_id}](${latest_url}) without this change, so there is nothing left for it to fix. Closing it; the branch is kept." >/dev/null
      gh api --method PATCH "repos/${REPO}/pulls/${pr}" -f state=closed >/dev/null
      echo "Closed #${pr}: the fix for #${issue}, which has nothing left to fix."
    done
  done
