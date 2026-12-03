#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/decide-gate-actions.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# What the merge gate's conclude job does with a verdict, decided in one place (FR-175).
#
# The conclude job used to decide in about twenty step conditions over the same handful of
# facts, eleven of them longer than 150 characters, so a change to one rule meant finding every
# condition that restated it. Each answer is now one output here, and each step asks only for
# its own: `if: steps.<id>.outputs.<action> == 'true'`. The table test in
# `cli/src/merge-gate-actions.test.ts` runs this over the whole input matrix against the
# conditions it replaced.
#
# The job asks more than once, because some facts exist only after a step has run: whether the
# forge will take the merge, whether the merge or the arming worked, whether the review was
# refused. A fact not known yet is empty, and an action that needs it is `false` until it is.
#
# Environment (each may be empty):
#   OUTCOME          the validated verdict: merge, approve, review, changes, remediated, invalid
#   AUTO_MERGE       `true` when this base merges unattended (the subject job's policy)
#   PROMOTION        `true` for a promotion pull request, which carries no single issue
#   GATE_MODE        fix or review (feature 007 X08)
#   MERGE_METHOD     squash, merge or rebase
#   REQUEST_OUTCOME  the outcome of the step that requests changes as a review
#   MERGEABLE        `true` when the forge will take the merge as it stands
#   DEFERRABLE       `true` when a rule is holding it and auto-merge can wait for the rule
#   ARMED            `true` when auto-merge was armed
#   MERGE_OUTCOME    the outcome of the merge step
#   APPLY_OUTCOME    the outcome of the step that applies the agent's output
# Outputs: one `<action>=true|false` per action below, and record_outcome, record_reason and
# record_detail for the run's outcome line.

set -euo pipefail

# The decision, as a function that sets one variable per action, so the table test can source
# this file and ask thousands of times in one shell.
# Every action is read back by name through ${!action} below, which shellcheck cannot follow.
# shellcheck disable=SC2034
decide_gate_actions() {
  local outcome="${OUTCOME:-}" auto="${AUTO_MERGE:-}" promotion="${PROMOTION:-}" mode="${GATE_MODE:-}"
  local method="${MERGE_METHOD:-}" request="${REQUEST_OUTCOME:-}" mergeable="${MERGEABLE:-}"
  local deferrable="${DEFERRABLE:-}" armed="${ARMED:-}" merged="${MERGE_OUTCOME:-}"
  local applied="${APPLY_OUTCOME:-}"

  # The verdict is `merge` and this base merges without a person: everything on the way to a
  # merge asks this first (FR-035).
  local unattended=false
  [ "$outcome" = merge ] && [ "$auto" = true ] && unattended=true
  local issue=true
  [ "$promotion" = true ] && issue=false

  # A promotion closes nothing on its own (FR-051).
  link_issue=$issue

  # Review mode: the findings become a change request apply-review answers (FR-024).
  request_review=false
  [ "$mode" = review ] && [ "$outcome" = changes ] && request_review=true
  release_for_apply_review=false
  [ "$issue" = true ] && [ "$outcome" = changes ] && release_for_apply_review=true
  hand_refused_review=false
  [ "$release_for_apply_review" = true ] && [ "$request" = failure ] && hand_refused_review=true
  dismiss_gate_reviews=false
  case "$outcome" in merge | approve) dismiss_gate_reviews=true ;; esac

  # The way to a merge: refuse closing commits under rebase (FR-030), ask the forge (FR-068),
  # then merge, or arm auto-merge where a rule is holding it (FR-080).
  refuse_closing_commits=false
  [ "$unattended" = true ] && [ "$method" = rebase ] && refuse_closing_commits=true
  check_preconditions=$unattended
  merge=false
  [ "$unattended" = true ] && [ "$mergeable" = true ] && merge=true
  arm=false
  [ "$unattended" = true ] && [ "$deferrable" = true ] && arm=true
  # A merge that failed goes to a person (FR-139).
  hand_failed_merge=false
  [ "$merged" = failure ] && hand_failed_merge=true
  # The forge would neither merge nor queue it.
  explain_refused=false
  if [ "$unattended" = true ] && [ "$mergeable" != true ] && { [ "$deferrable" != true ] || [ "$armed" != true ]; }; then
    explain_refused=true
  fi
  flag_refused=false
  [ "$issue" = true ] && [ "$explain_refused" = true ] && flag_refused=true

  release_remediated=false
  [ "$issue" = true ] && [ "$outcome" = remediated ] && release_remediated=true
  flag_review=false
  [ "$issue" = true ] && [ "$outcome" = review ] && flag_review=true
  release_review=$flag_review
  # A promotion has no single issue to flag, so a review verdict on one was silent: chain #267 sat
  # five days with every later promotion behind it. The pull request itself carries the label.
  flag_promotion_review=false
  [ "$promotion" = true ] && [ "$outcome" = review ] && flag_promotion_review=true
  # The verdict could not be applied (its push refused: the branch moved under the run), so
  # every step after the apply was skipped, `incomplete` does not run for a valid output, and
  # the belt keeps a reservation while its pull request is open: the issue stayed reserved
  # with no run behind it, apply-review's shape (evals #60 and #64). It goes to a person by the
  # labels a review verdict uses, on the pull request for a promotion (round 6, 03/12/2026).
  flag_unapplied=false
  [ "$issue" = true ] && [ "$applied" = failure ] && flag_unapplied=true
  release_unapplied=$flag_unapplied
  flag_unapplied_pr=false
  [ "$promotion" = true ] && [ "$applied" = failure ] && flag_unapplied_pr=true
  # An approval, or a merge this base does not take unattended, moves nothing (FR-035).
  say_approved=false
  if [ "$outcome" = approve ] || { [ "$outcome" = merge ] && [ "$auto" != true ]; }; then
    say_approved=true
  fi

  # The run's outcome line (FR-084), first match wins, in the order the old expression read.
  local refused_review=false
  [ "$outcome" = changes ] && [ "$request" = failure ] && refused_review=true
  if [ "$applied" = failure ]; then
    record_outcome="handed-to-human"
  elif [ "$refused_review" = true ]; then
    record_outcome="handed-to-human"
  elif [ "$unattended" = true ]; then
    record_outcome=acted
  elif [ "$outcome" = review ]; then
    record_outcome="handed-to-human"
  elif [ "$outcome" = invalid ]; then
    record_outcome="no-action"
  else
    record_outcome=acted
  fi
  if [ "$applied" = failure ]; then
    record_reason="review-requested"
    record_detail='The verdict could not be applied (the apply step says why), so nothing it asked for was done; a person has the change.'
  elif [ "$refused_review" = true ]; then
    record_reason="review-requested"
    record_detail='The gate asked for changes and the forge refused its review, so a person has the change.'
  elif [ "$outcome" = changes ]; then
    record_reason="changes-requested"
    record_detail='The gate requested changes as a review; apply-review makes them and the gate reviews again.'
  elif [ "$armed" = true ]; then
    record_reason="merge-armed"
    record_detail='The pull request is marked ready; the forge merges it when the rule holding it is satisfied.'
  elif [ "$unattended" = true ]; then
    record_reason=merged
    record_detail='The pull request was merged.'
  elif [ "$outcome" = review ]; then
    record_reason="review-requested"
    record_detail='The gate asked for a human; the assessment is on the issue.'
  elif [ "$outcome" = remediated ]; then
    record_reason=acted
    record_detail='The gate approved the pull request; this repository does not merge into that branch unattended, so it waits for a person.'
  elif [ "$outcome" = invalid ]; then
    record_reason="nothing-to-sweep"
    record_detail='The gate reached no verdict on this run.'
  else
    record_reason=approved
    record_detail='The gate approved the pull request; this repository does not merge into that branch unattended, so it waits for a person.'
  fi
}

# Every output, in one order, for the step and for the table test.
GATE_ACTIONS=(link_issue request_review release_for_apply_review hand_refused_review
  dismiss_gate_reviews refuse_closing_commits check_preconditions merge arm hand_failed_merge
  explain_refused flag_refused release_remediated flag_review release_review flag_promotion_review say_approved
  flag_unapplied release_unapplied flag_unapplied_pr
  record_outcome record_reason record_detail)

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  decide_gate_actions
  out="${GITHUB_OUTPUT:-/dev/stdout}"
  for action in "${GATE_ACTIONS[@]}"; do
    printf '%s=%s\n' "$action" "${!action}" >>"$out"
  done
fi
