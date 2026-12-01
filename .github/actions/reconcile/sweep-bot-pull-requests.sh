#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/reconcile/sweep-bot-pull-requests.sh. Profile digest: 2f3aa67d1219. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The reconcile belt's pull request sweep (moved out of the router's inline script, FR-174): for
# every open, non-draft bot pull request on this repository, approve its CI runs that wait for
# approval, hand one whose CI never appeared to a person after CI_WAIT_MINUTES, and dispatch the
# merge gate for one whose verdict is due. One pull request's failure is a warning, never the end
# of the sweep (FR-134).
#
# Reads: REPO, GH_TOKEN, DEFAULT_BRANCH, CI_WORKFLOW_NAME, CI_WAIT_MINUTES, MERGE_GATE_ATTEMPTS,
#        AUTO_MERGE_MODE, AUTO_MERGE_TARGETS, REVIEW_LABEL, BOT_LOGIN.
set -euo pipefail

# The rules both merge-gate sweeps share, in one file (feature 007 WF-13). It sources
# resolve-pr-issue.sh for pr_issues as well.
# shellcheck source=SCRIPTDIR/../merge-gate-sweep/merge-gate-sweep.sh
. "$(dirname "${BASH_SOURCE[0]}")/../merge-gate-sweep/merge-gate-sweep.sh"

# GitHub's runs list stopped returning runs that wait for approval to any filtered query --
# status=action_required, branch=, event=, head_sha= all answer nothing for them -- while the
# unfiltered list still shows them (chain #299, 30/11/2026: the belt never approved its CI). So the
# recent runs are read unfiltered and selected here.
# Read once per sweep: run id and branch of every CI run waiting for approval.
waiting="$(gh api "repos/$REPO/actions/runs?per_page=100" \
  --jq '.workflow_runs[] | select(.conclusion == "action_required" and .event == "pull_request" and .name == env.CI_WORKFLOW_NAME) | [.id, .head_branch] | @tsv' 2>/dev/null)" ||
  { echo "::warning::Could not list the runs waiting for approval; the next sweep will try again."; waiting=""; }

# Oldest first (009 FR-015): the forge lists newest first, which let a fresh pull request jump the
# queue on every sweep while an older one waited behind it for its gate.
gh api --paginate "repos/$REPO/pulls?state=open&per_page=100" |
  jq -s -r --arg repo "$REPO" --arg app "$BOT_LOGIN" '
    add // [] | sort_by(.number) | .[]
    | select(
          (.user.login == "github-actions[bot]" or .user.login == "app/github-actions" or .user.login == $app)
          and .draft == false
          and .head.repo.full_name == $repo
       )
    | [.number, .head.ref, .head.sha] | @tsv
  ' |
  while IFS=$'\t' read -r pr_number branch head_sha; do
    awk -F'\t' -v b="$branch" '$2 == b { print $1 }' <<<"$waiting" |
      while IFS= read -r run_id; do
        # One transient GitHub error must not end the sweep for every pull request
        # after this one: on 21/11/2026 a 502 put the error body where the run ids
        # go, approving "{" was a 404, and the chain canary's CI was never approved.
        case "$run_id" in '' | *[!0-9]*) continue ;; esac
        echo "Approving trusted bot run $run_id"
        gh api "repos/$REPO/actions/runs/$run_id/approve" --method POST ||
          echo "::warning::Could not approve run $run_id on PR #$pr_number; the next sweep will try again."
      done || echo "::warning::Could not list PR #$pr_number's runs awaiting approval; the next sweep will try again."

    if ! ci="$(gate_ci "$pr_number" "$head_sha" "$branch")"; then
      # A pull request opened with the workflow token raises no events, so its CI may never
      # start at all (FR-069). Warning about it every hour is a message nobody reads and a pull
      # request nobody looks at, so after the wait it becomes a review: the label is what a
      # person sees. The comment is written once, keyed on its own marker, because the belt runs
      # hourly for ever.
      # From the later of opening and the head commit: after a gate fix or apply-review push
      # the new head's CI is still to come, and timing from the opening handed it to a
      # person with "no CI after 900 minutes" while its run was queued (FR-142).
      opened_at=$(gh pr view "$pr_number" --repo "$REPO" --json createdAt --jq '.createdAt' 2>/dev/null || echo '')
      pushed_at=$(gh api "repos/$REPO/commits/$head_sha" --jq '.commit.committer.date' 2>/dev/null || echo '')
      if [ -n "$pushed_at" ] && [[ "$pushed_at" > "$opened_at" ]]; then opened_at="$pushed_at"; fi
      waited=0
      if [ -n "$opened_at" ]; then
        opened_epoch=$(date -u -d "$opened_at" +%s 2>/dev/null || echo 0)
        now_epoch=$(date -u +%s)
        [ "$opened_epoch" -gt 0 ] && waited=$(( (now_epoch - opened_epoch) / 60 ))
      fi

      if [ "$waited" -lt "${CI_WAIT_MINUTES:-45}" ]; then
        echo "PR #$pr_number head $head_sha has no completed $CI_WORKFLOW_NAME run yet (${waited}m of ${CI_WAIT_MINUTES:-45}m); the belt will look again."
        continue
      fi

      marker='<!-- no-ci-run -->'
      already=$(gh api "repos/$REPO/issues/$pr_number/comments?per_page=100" --paginate \
        --jq ".[] | select(.body | contains(\"$marker\")) | .id" 2>/dev/null | grep -c . || true)
      if [ "${already:-0}" -eq 0 ]; then
        body="${marker}"$'\n\n'"No ${CI_WORKFLOW_NAME} run has appeared on this pull request head after ${waited} minutes, so the merge gate has nothing to read and cannot decide anything."$'\n\n'"A pull request opened with the workflow token raises no events, which is the usual cause. The remedy is the framework App-token trigger: an empty commit pushed with the App identity, which is an event the forge does deliver. See the consumer skill, section: When no CI run appears on a bot pull request."
        gh pr comment "$pr_number" --repo "$REPO" --body "$body" >/dev/null ||
          echo "::warning::Could not comment on PR #$pr_number."
      fi
      # Every issue the pull request carries. This read an unset variable until WF-13, which
      # `set -u` turned into the end of the whole sweep for the first such pull request.
      while IFS= read -r carried_issue; do
        [ -n "$carried_issue" ] || continue
        gh issue edit "$carried_issue" --repo "$REPO" --add-label "$REVIEW_LABEL" >/dev/null 2>&1 || true
      done < <(pr_issues "$pr_number")
      echo "::warning::PR #$pr_number head $head_sha has no completed $CI_WORKFLOW_NAME run after ${waited}m; handed to a human."
      continue
    fi

    IFS=$'\t' read -r ci_run_id ci_conclusion ci_finished <<<"$ci"
    dispatch_gate_if_due "$pr_number" "$ci_run_id" "$ci_conclusion" "$ci_finished" ||
      echo "::warning::PR #$pr_number could not be swept; the next sweep will try again."
  done
