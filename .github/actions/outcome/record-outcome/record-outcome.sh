#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/outcome/record-outcome/record-outcome.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# One line per job saying what happened and why (FR-058).
#
# Nothing used to write a step summary, and every no-work path exited 0, so a run that
# decided to do nothing looked exactly like a run that did something: all green, no answer.
# Reading the logs of eleven skipped jobs to find out whether the loop was working was the
# ordinary way to answer "did anything happen last night".
#
# The line is machine-readable first and human-readable second, because both questions get
# asked: a metrics collector wants `outcome=` and `reason=`, and a person wants a sentence.
#
# `reason` comes from a closed enumeration. A code that is not in it fails the step rather
# than being written, because the value of a closed set is that a reader can enumerate the
# answers -- and a set that grows silently at each call site is not closed. Adding a reason
# means adding it here, where every reader can see the whole list.

set -euo pipefail

readonly OUTCOMES=(acted no-action handed-to-human failed)

readonly REASONS=(
  # A change advanced, or a job did the thing it exists to do.
  acted
  dispatched
  merged
  # The gate found nothing to stop the change and this repository does not merge that
  # branch unattended, so the pull request waits for a person with its labels intact.
  approved
  promoted
  labelled
  # The change is ready and the forge owns the merge now: a repository rule is holding the
  # pull request, auto-merge is armed, and it lands when the rule is satisfied (FR-080).
  merge-armed
  # The gate in shadow on a person's pull request posted its advisory verdict and changed
  # nothing (feature 007 X11, FR-027).
  advised
  # Nothing to do, and why not.
  # The shadow gate had no verdict to give: the agent did not finish, or answered with
  # something advice cannot be (FR-027).
  no-verdict
  soak-pending
  # Refine said another issue must land first and it has not (feature 007 X12).
  blocked
  hold
  rollback
  hotfix
  already-present
  no-eligible-change
  no-route
  not-a-stage
  no-linked-issue
  missing-required-label
  duplicate-in-flight
  clear-to-proceed
  # A work label went on a closed issue: nothing starts, and the person who added it is told.
  issue-closed
  nothing-to-sweep
  # The belt started recently or is waiting or running, so the router run that looked
  # left it alone (FR-138, FR-173).
  belt-recent
  # The deploy watch (feature 008): a deployment failed, stalled, never started or does not
  # answer, and a person has one issue for it; or the environment is healthy again.
  deploy-failed
  deploy-stalled
  deploy-missing
  deploy-unhealthy
  deploy-recovered
  # Every stage carries the content of the ones after it, so there is nothing to carry back
  # down the chain (FR-079).
  stages-aligned
  # CI's report of a break on a stage branch or a promotion (FR-153): an implement issue was
  # opened for it, or the run had not failed or its branch was green again by the time it was
  # read, or the route itself could not finish.
  fix-requested
  ci-recovered
  ci-break-failed
  # The break was transient (a rate limit, a download that timed out), so its failed jobs were
  # re-run instead of an issue being opened.
  ci-transient-rerun
  # A person's push to a stage branch left open agent pull requests conflicting, and the merged
  # pull request it came from (or the commit) was told which; or that push was told already; or
  # it conflicted nothing (T236).
  churn-reported
  churn-already-reported
  no-churn
  # The forge refused a workflow dispatch this job asked for; the next run tries again (FR-173).
  dispatch-refused
  # The promotion route stopped on an error before it could say what it moved (FR-055, FR-058).
  # Written inside an expression, which the route matrix could not see until 30/11/2026, so the
  # step that should have said "failed" failed instead (FR-161).
  promotion-failed
  # The stage a promotion would leave is red: its required check failed at its tip, so nothing
  # is promoted from it until CI is green there again (012 T017, decision D17).
  stage-red
  # A human is needed, or the machinery could not proceed.
  conflict-handed-off
  review-requested
  # A reviewer asked for changes on the pull request; apply-review answers it, not the gate
  # (T246). Missing from this list until 20/11/2026, so the gate's step failed on first use.
  changes-requested
  # The implementing worker asked the kit for the whole change and the kit declined:
  # refused before it wrote anything, or failed its own gates after. Its reason token
  # is its own vocabulary and belongs in the detail sentence, not in this set -- what
  # this loop did is the same either way, which is hand the issue back.
  pipeline-declined
  # The forge refused a token outright, or its API budget ran out. Both used to read as
  # `timed-out` after an hour of polling an answer that was never coming (007 APP-03, QA-10);
  # an expired key on a served repository in 2026 looked like a quiet day for two months.
  credential-refused
  # The model credential is accepted and its account will not pay for a run: the validate
  # route's credit probe (FR-161; the same expression blindness as promotion-failed).
  no-model-credit
  rate-limited
  budget-exhausted
  egress-blocked
  runner-offline
  # The runner preflight's own two. It checks out this action beside its own script and writes
  # through it, so runner-offline is an annotation like every other outcome (FR-173).
  runners-online
  runner-unverifiable
  # The worker's activation failed, so no agent ran and no later job could release the issue
  # (incident I-22).
  activation-failed
  not-authorised
  # A scheduled run on a repository doctor has not armed: it classifies nothing and stops (001 T193).
  not-armed
  invalid-input
  # The loop digest (feature 009 FR-022): the digest issue was rewritten, or it is less than a
  # day old by the timestamp it carries and nothing was written.
  digest-written
  digest-current
  # The documentation audit is off, or a report or an audit is within docsAudit.everyDays, so
  # the belt started none (feature 009 FR-028).
  docs-audit-not-due
)

in_list() {
  local needle="$1"
  shift
  local candidate
  for candidate in "$@"; do
    [ "$candidate" = "$needle" ] || continue
    return 0
  done
  return 1
}

: "${OUTCOME:?record-outcome: OUTCOME is required}"
: "${REASON:?record-outcome: REASON is required}"

ROUTE="${ROUTE:--}"
SUBJECT="${SUBJECT:--}"
DETAIL="${DETAIL:-}"

if ! in_list "$OUTCOME" "${OUTCOMES[@]}"; then
  echo "::error::record-outcome: '${OUTCOME}' is not an outcome. One of: ${OUTCOMES[*]}." >&2
  exit 1
fi

if ! in_list "$REASON" "${REASONS[@]}"; then
  echo "::error::record-outcome: '${REASON}' is not in the reason enumeration. Add it to payload/actions/outcome/record-outcome/record-outcome.sh, where every reader can see the whole list, or use one of: ${REASONS[*]}." >&2
  exit 1
fi

line="outcome=${OUTCOME} route=${ROUTE} subject=${SUBJECT} reason=${REASON}"

{
  echo "${line}"
  [ -z "$DETAIL" ] || echo "${DETAIL}"
} >>"${GITHUB_STEP_SUMMARY:-/dev/stdout}"

# The annotations are the difference between a summary somebody has to open and an answer
# on the run's own page. They are also the metrics contract (feature 006 FR-007, review QA-01):
# every outcome is an annotation, `acted` included, so a collector reads one check run's
# annotations instead of downloading and scraping job logs -- the most expensive call the forge
# offers, and the one the rate limit runs out on.
#
# The message is escaped as the workflow-command rules require (`%`, carriage return and line
# feed as `%25`, `%0D`, `%0A`), and the forge decodes it into the annotation. Unescaped, a newline
# in the detail ended the annotation and left the rest as a plain log line, and a `%` could be
# decoded into something the detail never said (audit 03 G5, 007 T174). The summary above keeps
# the text as written: it is Markdown, not a command.
escape_data() {
  local value="$1"
  value="${value//%/%25}"
  value="${value//$'\r'/%0D}"
  value="${value//$'\n'/%0A}"
  printf '%s' "$value"
}
message="$(escape_data "${line}${DETAIL:+ -- }${DETAIL}")"
case "$OUTCOME" in
  handed-to-human) echo "::warning::${message}" ;;
  failed) echo "::error::${message}" ;;
  *) echo "::notice::${message}" ;;
esac
