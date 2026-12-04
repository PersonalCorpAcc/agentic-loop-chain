#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/gate-dispatch/gate-dispatch.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
# shellcheck shell=bash
#
# What the router's two merge-gate sweeps share (feature 007 WF-13, FR-036). The conflict
# sweep (after a merge) and the hourly belt each carried their own copy of these
# rules, about 150 lines apiece, and the copies had already drifted: one read mergeability
# through REST and the other through GraphQL, one counted any CI event and the other only
# pull_request, and the belt's copy handed a no-CI pull request's issue to a person through
# a variable that was never set. One file, sourced by both, so a rule changes once.
#
# Sourced, not run. The caller sets:
#   REPO               owner/name
#   GH_TOKEN           a token that can read pull requests and dispatch workflows
#   DEFAULT_BRANCH     the ref the gate is dispatched at (FR-025)
#   CI_WORKFLOW_NAME   the CI workflow whose verdict the gate reads
#   MERGE_GATE_ATTEMPTS  failed gate attempts allowed on one CI verdict before parking
#   CI_RERUNS          re-runs of a CI run whose runner was lost, before the gate sees it (009
#                      FR-012; 0 turns it off); CI_RERUN_WHOLE_AFTER_HOURS, after which the whole
#                      run is re-run rather than its failed jobs, whose artefacts may have expired
#   RED_BASE_WAIT_HOURS  how long a pull request failing exactly as its base fails waits before
#                      the gate spends an attempt on it (009 FR-013; 0 turns it off)
#   REVIEW_LABEL       what a stranded pull request is labelled (009 FR-014)
#   MERGE_METHOD       the profile's merge method: how a red pull request whose base moved after
#                      its CI run takes the new base (001 T243); unset, it is left to the gate
# and gets the functions below. Every lookup is through `gh`, so a test can stand in for it.

# pr_issues: every issue a pull request carries, one rule (FR-030, FR-056).
# shellcheck source=SCRIPTDIR/../../tracking/resolve-pr-issue/resolve-pr-issue.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tracking/resolve-pr-issue/resolve-pr-issue.sh"
# The gate's markers are read by the one rule (deep review P-02): on a line of their own, outside a
# fence, so a verdict quoted in a comment is not a verdict.
# shellcheck source=SCRIPTDIR/../../lib/grep-q/grep-q.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/grep-q/grep-q.sh"
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"
# shellcheck source=SCRIPTDIR/../../lib/router-dispatch/router-dispatch.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/router-dispatch/router-dispatch.sh"

# mergeable_state and pr_merge_state: asked until GitHub has computed them, DIRTY counted as a
# conflict (deep review X-06).
# shellcheck source=SCRIPTDIR/../../lib/mergeable/mergeable.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/mergeable/mergeable.sh"

# A gate already queued or running for this pull request will read the same CI verdict; a
# second dispatch queues behind merge-belt and the single-slot queue cancels it.
#
# So this is a pre-filter (decision D4): `merge-belt-<base>` is what makes a duplicate gate
# harmless, and this only avoids starting one. It matches the exact title a *dispatch*
# renders, which is the only shape that carries a pull request number -- a gate a human
# starts with the `merge-gate` label, or one a failed CI run triggers, has a different run
# name and is invisible here. That is acceptable for a filter and would not be for a guard.
gate_is_live() {
  local pr="$1" status live
  for status in queued in_progress waiting pending; do
    live=$(gh api "repos/$REPO/actions/workflows/work-router.yml/runs?status=$status&per_page=100" \
      --jq "[.workflow_runs[] | select(.display_title == \"Working (Merge Gate): PR #${pr}\")] | length" 2>/dev/null || echo 0)
    [ "${live:-0}" -eq 0 ] || return 0
  done
  return 1
}

# The newest concluded (success, failure, or timed_out as failure: FR-142) pull_request run of the CI workflow matching a
# runs query (`head_sha=...` or `branch=...`), as `id<TAB>conclusion<TAB>updated_at`, or
# nothing. pull_request only: the gate judges the merge result, and a push run on the bot's
# branch judged something else.
ci_verdict() {
  gh api "repos/$REPO/actions/runs?$1&per_page=100" \
    --jq '[.workflow_runs[]
      | select(.name == env.CI_WORKFLOW_NAME and .event == "pull_request" and .status == "completed"
               and (.conclusion == "success" or .conclusion == "failure" or .conclusion == "timed_out"))]
      | sort_by(.created_at) | last // empty
      | [.id, (if .conclusion == "timed_out" then "failure" else .conclusion end), .updated_at] | @tsv'
}

# The CI verdict the gate should act on for one pull request, as ci_verdict prints it.
# Returns 1, printing nothing, when there is none yet and the pull request does not conflict:
# its own CI is still to come, and what to do about that is the caller's.
#
# A conflicting pull request has no merge ref for GitHub to build, so a `pull_request` CI
# workflow can never run on that head: refs/pull/N/merge is a 404 for as long as the conflict
# lasts. Waiting for a verdict that cannot arrive deadlocks the belt, because resolving the
# conflict is the gate's own job. So fall back to the branch's last verdict; the gate stays on
# the remediation path and cannot merge on a stale conclusion. With no verdict anywhere the
# gate goes in with none (`none`, `unknown`) to resolve the conflict, and the head commit's
# date stands in for the CI time, so a verdict already given on this head is not repeated
# (FR-108, incident I-12).
gate_ci() {
  local pr="$1" head_sha="$2" branch="$3" ci
  ci="$(ci_verdict "head_sha=$head_sha")"
  if [ -n "$ci" ]; then
    printf '%s\n' "$ci"
    return 0
  fi
  [ "$(mergeable_state "$pr")" = "CONFLICTING" ] || return 1
  ci="$(ci_verdict "branch=$branch")"
  if [ -n "$ci" ]; then
    echo "PR #$pr conflicts, so CI cannot run on $head_sha at all; gating on the branch's last verdict." >&2
    printf '%s\n' "$ci"
    return 0
  fi
  echo "PR #$pr conflicts and CI has never run on it; dispatching the gate to resolve the conflict." >&2
  gh api "repos/$REPO/commits/$head_sha" --jq '"none\tunknown\t" + .commit.committer.date'
}

# The newest terminal gate verdict on a pull request or any issue it carries, as a timestamp,
# or nothing. A verdict is a comment carrying BOTH the gate marker and a `**Verdict:**` line;
# progress comments and failed attempts carry neither pair, so a crashed gate never masks a
# pull request from later sweeps. Every carried issue, not the first: a promotion under
# `env-promotion` carries a set, and a verdict recorded on another of them would not be seen
# at all (FR-056).
latest_gate_verdict() {
  local pr="$1" subject
  {
    printf '%s\n' "$pr"
    pr_issues "$pr"
  } | while IFS= read -r subject; do
    [ -n "$subject" ] || continue
    gh api "repos/$REPO/issues/$subject/comments?per_page=100" --paginate \
      --jq "${MARKERS_JQ}"'.[] | select((.body | marker_present("agent-merge-gate")) and (.body | contains("**Verdict:**"))) | .created_at' 2>/dev/null || true
  done | sort | tail -n 1
}

# The word of the newest terminal gate verdict (`approve`, `merge`, `review`, `remediated`), over
# the same subjects as latest_gate_verdict, or nothing.
latest_gate_verdict_word() {
  local pr="$1" subject
  {
    printf '%s\n' "$pr"
    pr_issues "$pr"
  } | while IFS= read -r subject; do
    [ -n "$subject" ] || continue
    # shellcheck disable=SC2016 # $v is jq's, not the shell's
    gh api "repos/$REPO/issues/$subject/comments?per_page=100" --paginate \
      --jq "${MARKERS_JQ}"'.[] | select(.body | marker_present("agent-merge-gate")) | (.body | capture("\\*\\*Verdict:\\*\\* *(?<word>[a-z]+)")?) as $v | select($v != null) | [.created_at, $v.word] | @tsv' 2>/dev/null || true
  done | sort | tail -n 1 | cut -f2
}

# Whether the repository's auto-merge policy, as installed now, merges into this base unattended:
# the same rule as the gate's own policy step. AUTO_MERGE_MODE and AUTO_MERGE_TARGETS are the
# caller's, projected from the profile.
policy_merges_unattended() {
  local base="$1"
  [ "${AUTO_MERGE_MODE:-off}" != off ] && [ -n "$base" ] || return 1
  printf '%s\n' "${AUTO_MERGE_TARGETS:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep_q -xF -- "$base"
}

# Failed gate attempts (the attempt marker) since a CI verdict's time, on the pull request and
# every issue it carries: a budget counted against one of a promotion's issues is a fraction of
# the budget the gate is meant to have (FR-056).
gate_attempts_since() {
  local pr="$1" since="$2" subject
  {
    printf '%s\n' "$pr"
    pr_issues "$pr"
  } | while IFS= read -r subject; do
    [ -n "$subject" ] || continue
    SINCE="$since" gh api "repos/$REPO/issues/$subject/comments?per_page=100" --paginate \
      --jq "${MARKERS_JQ}"'.[] | select(.body | marker_present("agent-merge-gate-attempt")) | select(.created_at > env.SINCE) | .id' 2>/dev/null || true
  done | grep -c . || true
}

# A CI run whose runner went away under it (009 FR-012): a failed job with no failed step, or
# GitHub's own words for a lost or shut-down runner in its annotations. The work is not at fault,
# so the run is re-run, up to CI_RERUNS times counted by the run's own attempt number (nothing
# to record), before the gate spends an attempt repairing a failure that is not there. Failed jobs
# only while the run is young; the whole run once the earlier jobs' artefacts may have expired.
# Prints what it did and returns 0 when it re-ran.
rerun_if_runner_lost() {
  local pr="$1" run_id="$2" attempt created age_hours lost scope reruns="${CI_RERUNS:-2}"
  [ "$reruns" -gt 0 ] && [ -n "$run_id" ] || return 1
  read -r attempt created <<<"$(gh api "repos/$REPO/actions/runs/$run_id" --jq '"\(.run_attempt // 1) \(.created_at // "")"' 2>/dev/null || true)"
  [ -n "${attempt:-}" ] && [ "$attempt" -le "$reruns" ] || return 1
  lost="$(gh api "repos/$REPO/actions/runs/$run_id/jobs?per_page=100" \
    --jq '[.jobs[] | select(.conclusion == "failure") | select(([.steps[]? | select(.conclusion == "failure")] | length) == 0)] | length' 2>/dev/null || echo 0)"
  [ "${lost:-0}" -gt 0 ] || return 1
  age_hours=0
  [ -n "${created:-}" ] && age_hours=$(( ($(date -u +%s) - $(date -u -d "$created" +%s)) / 3600 ))
  scope=rerun-failed-jobs
  [ "$age_hours" -lt "${CI_RERUN_WHOLE_AFTER_HOURS:-6}" ] || scope=rerun
  if gh api --method POST "repos/$REPO/actions/runs/$run_id/$scope" >/dev/null 2>&1; then
    echo "PR #$pr: CI run $run_id lost its runner (attempt $attempt of $((reruns + 1))); re-ran it ($scope) instead of dispatching the gate."
    return 0
  fi
  echo "::warning::PR #$pr: CI run $run_id lost its runner, and the re-run was refused; the gate will look at it."
  return 1
}

# The pull request fails exactly as its base does (009 FR-013): every job that failed on it also
# failed on the base's newest push run, which started within RED_BASE_WAIT_HOURS. Repairing that
# on the pull request is repairing the base in the wrong place, so it waits. Returns 0 to wait.
base_is_red_alike() {
  local pr="$1" run_id="$2" base base_run base_created ours theirs age_hours
  local wait_hours="${RED_BASE_WAIT_HOURS:-2}"
  [ "$wait_hours" -gt 0 ] && [ -n "$run_id" ] || return 1
  base="$(gh pr view "$pr" --repo "$REPO" --json baseRefName --jq '.baseRefName' 2>/dev/null || true)"
  [ -n "$base" ] || return 1
  read -r base_run base_created <<<"$(gh api "repos/$REPO/actions/runs?branch=$base&event=push&status=completed&per_page=20" \
    --jq '[.workflow_runs[] | select(.name == env.CI_WORKFLOW_NAME)] | first // empty | "\(.id) \(.created_at) \(.conclusion)"' 2>/dev/null |
    awk '$3 == "failure" { print $1, $2 }' || true)"
  [ -n "${base_run:-}" ] || return 1
  age_hours=$(( ($(date -u +%s) - $(date -u -d "$base_created" +%s)) / 3600 ))
  [ "$age_hours" -lt "$wait_hours" ] || return 1
  ours="$(gh api "repos/$REPO/actions/runs/$run_id/jobs?per_page=100" --jq '.jobs[] | select(.conclusion == "failure") | .name' 2>/dev/null | sort -u)"
  theirs="$(gh api "repos/$REPO/actions/runs/$base_run/jobs?per_page=100" --jq '.jobs[] | select(.conclusion == "failure") | .name' 2>/dev/null | sort -u)"
  [ -n "$ours" ] && [ -z "$(comm -23 <(printf '%s\n' "$ours") <(printf '%s\n' "$theirs"))" ] || return 1
  echo "PR #$pr fails as its base $base does (run $base_run, ${age_hours}h ago); waiting up to ${wait_hours}h for the base rather than spending a gate attempt."
  return 0
}

# A red CI run older than its base's tip (feature 001 T243, decision D17). CI on a pull request
# tests the merge of its head into its base as the base stood when the run started, and a re-run
# replays that same merge: when the base has moved since -- the fix for this failure landed on it,
# usually -- a re-run fails again for a reason that no longer exists, and the gate would spend an
# attempt repairing it. Only a new push to the head rebuilds the merge, and the loop pushes no empty
# commit. How the head may take the base is the merge method's (constitution, Constraints):
#   merge, squash  the forge is asked to update the branch (PUT pulls/N/update-branch, which merges
#                  the base into the head), pinned to the head CI judged so a newer push is never
#                  overwritten; the App's push starts CI afresh and the gate reads that instead.
#   rebase         the head may not take a merge commit, so the pull request is a person's: labelled
#                  REVIEW_LABEL and told once per head commit, keyed on `<!-- base-moved: <head sha> -->`.
# A snapshot promotion (its body carries `promotion-snapshot:`) is left alone: the promotion route
# replaces a red snapshot with a newer one (FR-153), and a merge into it would change what it is a
# snapshot of. Returns 0 when it acted, so the gate is not dispatched on the stale run; 1 otherwise,
# including when the forge refused the update (a conflict, a head that moved): the gate decides.
# MERGE_METHOD is the caller's, projected from the profile; unset, nothing is done.
update_if_base_moved() {
  local pr="$1" run_id="$2" meta base head_sha snapshot ran_at base_at marker
  [ -n "${MERGE_METHOD:-}" ] && [ -n "$run_id" ] || return 1
  meta="$(gh api "repos/$REPO/pulls/$pr" \
    --jq '[.base.ref, .head.sha, ((.body // "") | contains("promotion-snapshot:"))] | @tsv' 2>/dev/null || true)"
  IFS=$'\t' read -r base head_sha snapshot <<<"$(printf '%s' "$meta" | tr -d '\r')"
  [ -n "${base:-}" ] && [ -n "${head_sha:-}" ] && [ "${snapshot:-}" != true ] || return 1
  ran_at="$(gh api "repos/$REPO/actions/runs/$run_id" --jq '.run_started_at // .created_at // ""' 2>/dev/null | tr -d '\r' || true)"
  base_at="$(gh api "repos/$REPO/commits/$base" --jq '.commit.committer.date // ""' 2>/dev/null | tr -d '\r' || true)"
  [ -n "$ran_at" ] && [ -n "$base_at" ] && [[ "$base_at" > "$ran_at" ]] || return 1

  case "$MERGE_METHOD" in
    merge | squash)
      if gh api --method PUT "repos/$REPO/pulls/$pr/update-branch" -f "expected_head_sha=$head_sha" >/dev/null 2>&1; then
        echo "PR #$pr: CI run $run_id failed against $base as it stood before $base_at; asked the forge to update the branch from $base, so CI runs on today's $base instead of the gate repairing a stale run."
        return 0
      fi
      echo "::warning::PR #$pr: its base $base moved after CI run $run_id, and the forge refused to update the branch (a conflict, or a newer head); the gate will look at it."
      return 1
      ;;
    rebase)
      # Read and written by the one marker rule (markers.sh): a quoted marker is not one.
      marker="$(marker_line base-moved "$head_sha")"
      if gh api "repos/$REPO/issues/$pr/comments?per_page=100" --paginate --jq '.[].body' 2>/dev/null | marker_has base-moved "$head_sha"; then
        echo "PR #$pr: its base $base moved after CI run $run_id; already handed to a person on this head."
        return 0
      fi
      gh issue edit "$pr" --repo "$REPO" --add-label "${REVIEW_LABEL:-review}" >/dev/null 2>&1 ||
        echo "::warning::#${pr}: could not add ${REVIEW_LABEL:-review}."
      gh pr comment "$pr" --repo "$REPO" --body "${marker}
This pull request's CI failed against \`${base}\` as it stood before ${base_at}, and \`${base}\` has moved since. A re-run would test the same old merge, and under the \`rebase\` merge method the loop does not merge \`${base}\` into the branch, so it is handed to a person: rebase the branch onto \`${base}\` and push with \`--force-with-lease\`, and CI runs on the new head." >/dev/null 2>&1 ||
        echo "::warning::PR #$pr: could not say its base moved; the review label still marks it."
      echo "PR #$pr: its base $base moved after CI run $run_id; under rebase that is a person's, labelled ${REVIEW_LABEL:-review}."
      return 0
      ;;
  esac
  return 1
}

# A pull request the gate's budget ran out on, told once and handed to a person (009 FR-014). It
# used to be skipped in silence on every sweep after, waiting for somebody to notice.
announce_stranded() {
  local pr="$1" attempts="$2"
  if gh api "repos/$REPO/issues/$pr/comments?per_page=100" --paginate --jq '.[].body' 2>/dev/null | marker_present gate-stranded; then
    return 0
  fi
  gh issue edit "$pr" --repo "$REPO" --add-label "${REVIEW_LABEL:-review}" >/dev/null 2>&1 ||
    echo "::warning::#${pr}: could not add ${REVIEW_LABEL:-review}."
  gh pr comment "$pr" --repo "$REPO" --body "<!-- gate-stranded -->
The merge gate has spent its $attempts attempts on this pull request's current CI result without reaching a verdict, so it stops here and the pull request is a person's. A new push, or a new CI result, gives it a fresh budget." >/dev/null 2>&1 ||
    echo "::warning::PR #$pr: could not say it is stranded; the review label still marks it."
}

# Decide whether one pull request with a CI verdict gets a gate now, and dispatch it if so.
# Says what it decided either way, because a sweep's no-action case is per pull request.
dispatch_gate_if_due() {
  local pr="$1" ci_run_id="$2" ci_conclusion="$3" ci_finished="$4" verdict attempts head blocked word
  [ "$ci_run_id" != none ] || ci_run_id=""

  # Pull requests the gate will not assess leave no verdict and no attempt marker, so without
  # these two checks every sweep dispatched them again, for ever, each run holding the base's
  # merge-belt lock while real gates queued behind it (FR-135, incident I-13).
  #
  # One that carries no issue: a sync or probe branch. A promotion is still dispatched, because
  # the gate hands a promotion it cannot assess to a person, which is a verdict.
  if [ -z "$(pr_issues "$pr" 2>/dev/null | grep . || true)" ]; then
    head="$(gh pr view "$pr" --repo "$REPO" --json headRefName --jq '.headRefName' 2>/dev/null || true)"
    case "$head" in
      promote/*) ;;
      *)
        echo "PR #$pr carries no issue this loop knows; the gate does not assess it, so it is not dispatched."
        return 0
        ;;
    esac
  fi
  # One a person has asked to change: the gate's own rule, read from the gate's own script.
  blocked="$(PR="$pr" REPO="$REPO" GITHUB_OUTPUT=/dev/stdout \
    bash "$(dirname "${BASH_SOURCE[0]}")/../../gate/gate-review/review-blocked.sh" 2>/dev/null |
    sed -n 's/^review_blocked=//p' | tail -n 1 || true)"
  if [ "$blocked" = true ]; then
    echo "PR #$pr: a person has requested changes; it is theirs or apply-review's, not the gate's."
    return 0
  fi

  # A recorded verdict counts only when it is NEWER than the CI verdict; the old existence
  # check made the gate one-shot per pull request.
  verdict="$(latest_gate_verdict "$pr")"
  if [ -n "$verdict" ] && [ "$verdict" \> "$ci_finished" ]; then
    # Except a clean assessment left to a person under a policy that has since changed: once
    # the base merges unattended, that pull request merges itself if the gate looks again, and
    # nothing else will make it look (FR-109, incident I-14).
    word="$(latest_gate_verdict_word "$pr")"
    if [ "$word" = approve ] &&
      policy_merges_unattended "$(gh pr view "$pr" --repo "$REPO" --json baseRefName --jq '.baseRefName' 2>/dev/null || true)"; then
      echo "PR #$pr: the gate approved it for a person to merge, and its base now merges unattended; re-assessing under the new policy."
    # Or one it approved or armed that has conflicted since: CI cannot run on a conflicting head,
    # so the CI time never moves past the verdict and nothing else would look again (FR-139).
    # Resolving the conflict is the gate's job.
    elif { [ "$word" = merge ] || [ "$word" = approve ]; } && [ "$(mergeable_state "$pr")" = CONFLICTING ]; then
      echo "PR #$pr: the gate's '$word' verdict predates a conflict with its base; dispatching the gate to resolve it."
    else
      echo "PR #$pr: the gate's verdict ($verdict) is newer than CI ($ci_finished); not dispatching."
      return 0
    fi
  fi
  attempts="$(gate_attempts_since "$pr" "$ci_finished")"
  if [ "${attempts:-0}" -ge "$MERGE_GATE_ATTEMPTS" ]; then
    echo "PR #$pr already consumed $attempts gate attempts on this CI verdict; parking for review."
    announce_stranded "$pr" "$attempts"
    return 0
  fi
  # A red CI that is not the change's: the runner went away, or the base is red the same way.
  if [ "$ci_conclusion" = failure ]; then
    rerun_if_runner_lost "$pr" "$ci_run_id" && return 0
    base_is_red_alike "$pr" "$ci_run_id" && return 0
    update_if_base_moved "$pr" "$ci_run_id" && return 0
  fi
  if gate_is_live "$pr"; then
    echo "PR #$pr: a merge-gate run is already live; not dispatching another."
    return 0
  fi

  echo "Dispatching the merge gate for PR #$pr (CI $ci_conclusion, run ${ci_run_id:-none}, attempt $((attempts + 1)) of $MERGE_GATE_ATTEMPTS)."
  # `ci-conclusion` is a choice input (success, failure, action_required): GitHub refuses any
  # other value with a 422. With no CI at all (FR-108) the input is left out, and the gate's
  # subject step finds no check run and records `unknown` itself (FR-131, incident I-15).
  local conclusion_input=()
  case "$ci_conclusion" in
    success | failure | action_required) conclusion_input=("ci-conclusion=$ci_conclusion") ;;
  esac
  # One refused dispatch must not end the sweep: every pull request after it would never be
  # looked at, which is how a whole board sits still behind one bad pull request (FR-131).
  if ! dispatch_route merge-gate "pr-number=$pr" "${conclusion_input[@]}" "ci-run-id=$ci_run_id" "attempts_so_far=$attempts"; then
    echo "::error::The merge-gate dispatch for PR #$pr was refused; the sweep goes on to the next pull request."
  fi
  return 0
}
