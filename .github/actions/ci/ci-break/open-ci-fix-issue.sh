#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/ci/ci-break/open-ci-fix-issue.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# CI failed where no agent's own pull request will fix it: on a push to a stage branch, or on a
# promotion or back-propagation pull request, which is a snapshot and is not changed in place.
# Opens one implement issue for the break, carrying what CI reported, so the fix lands in the
# branch implement starts from like any other change (FR-153). Two changes that each passed on
# their own and do not compile together is the usual cause (incident I-06).
#
# Reads:
#   REPO         owner/name
#   RUN_ID       the CI run that failed
#   BRANCH       where it failed: the pushed stage branch, or the pull request's base
#   PR           the pull request it failed on, when it was one
#   BASE_BRANCH  where implement starts from, and so where the fix lands
#   WORK_LABEL   the label that starts implement (an App-token label event routes it)
#   MAX_LOG      bytes of CI output to carry into the issue (default 6000)
#   CI_RERUNS    how many times a run that failed for a transient reason is re-run before an
#                issue is opened for it, counted by the run's own attempt (the profile's
#                limits.ciReruns, as the merge gate counts a lost runner; unset, its default 2)
# Writes outcome=, reason= and issue= to GITHUB_OUTPUT.
set -euo pipefail

: "${REPO:?}" "${RUN_ID:?}" "${BRANCH:?}" "${BASE_BRANCH:?}" "${WORK_LABEL:?}"
out="${GITHUB_OUTPUT:-/dev/null}"
MARKER="<!-- ci-break -->"

finish() {
  printf 'outcome=%s\nreason=%s\nissue=%s\n' "$1" "$2" "${3:-}" >>"$out"
  echo "$4"
  exit 0
}

# The run itself, re-read: a dispatch is a claim, and the forge is the record.
run="$(gh api "repos/${REPO}/actions/runs/${RUN_ID}" \
  --jq '[.conclusion // "", .head_sha, .head_branch // "", .event, .html_url, (.workflow_id | tostring), ((.run_attempt // 1) | tostring)] | join("\u001f")')"
# A unit separator, not a tab: a tab is whitespace to `read`, so an empty conclusion (a run not yet
# finished) was dropped and every field after it shifted one place.
IFS=$'\x1f' read -r conclusion head_sha head_branch event url workflow_id run_attempt <<<"$run"
case "$conclusion" in
  failure | timed_out) ;;
  *) finish no-action ci-recovered "" "Run ${RUN_ID} concluded '${conclusion}', not a failure; nothing to fix." ;;
esac

# Already green again: a newer run of the same workflow, for the same branch and event, passed.
latest="$(gh api "repos/${REPO}/actions/workflows/${workflow_id}/runs?branch=${head_branch}&event=${event}&status=completed&per_page=1" \
  --jq '.workflow_runs[0] | [.id, .conclusion] | @tsv' 2>/dev/null || true)"
if [ -n "$latest" ]; then
  IFS=$'\t' read -r latest_id latest_conclusion <<<"$latest"
  if [ "$latest_id" != "$RUN_ID" ] && [ "$latest_conclusion" = success ]; then
    finish no-action ci-recovered "" "A newer run (${latest_id}) on ${head_branch} passed; the break is gone."
  fi
fi

# One fix at a time. A second break while one is open is almost always the same one seen from
# another branch -- the push to dev, then the promotion carrying it -- and two agents fixing one
# break produce two conflicting pull requests.
# One open issue per broken branch, and only the App's own (FR-172): a break on test is not
# fixed by the issue for dev, and a marker anyone types into an issue must not silence the route.
BRANCH_MARKER="<!-- ci-break-branch: ${BRANCH} -->"
open="$(gh api "repos/${REPO}/issues?state=open&per_page=100" --paginate \
  --jq ".[] | select(.pull_request == null)
    | select((.user.login // \"\") == \"${BOT_LOGIN:-}\" or (.user.login // \"\") == \"github-actions[bot]\")
    | select((.body // \"\") | contains(\"${MARKER}\") and contains(\"${BRANCH_MARKER}\")) | .number")"
open="${open%%$'\n'*}"
if [ -n "$open" ]; then
  finish no-action duplicate-in-flight "$open" "Issue #${open} is already fixing a CI break; not opening another for run ${RUN_ID}."
fi

failed_jobs="$(gh api "repos/${REPO}/actions/runs/${RUN_ID}/jobs?per_page=100" \
  --jq '[.jobs[] | select(.conclusion == "failure" or .conclusion == "timed_out") | .name] | join(", ")')"
[ -n "$failed_jobs" ] || failed_jobs="(no job named; see the run)"

# The errors CI annotated, which is where a compiler or test runner puts what matters; the tail
# of the failed steps when it annotated nothing. Without colour codes or timestamps, and capped.
log="$(gh run view "$RUN_ID" --repo "$REPO" --log-failed 2>/dev/null || true)"
clean="$(printf '%s\n' "$log" | cut -f3- | sed -E 's/\x1b\[[0-9;]*m//g; s/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z ?//')"
excerpt="$(printf '%s\n' "$clean" | grep -F '##[error]' | sed 's/.*##\[error\]//' | awk 'NR <= 40' || true)"
[ -n "$excerpt" ] || excerpt="$(printf '%s\n' "$clean" | tail -n 40)"
excerpt="$(printf '%s' "$excerpt" | { head -c "${MAX_LOG:-6000}"; cat >/dev/null; })"
[ -n "$excerpt" ] || excerpt="(CI produced no log this job could read; see the run.)"

# A failure the code did not cause: the forge's rate limit, a download that timed out, a registry
# that answered 5xx. No change fixes it, and an issue sends an agent to look for one (Software
# Factory Manager, 02/12/2026: a rate-limited compile opened an implement issue). Re-run the failed
# jobs instead, a bounded number of times; a run that fails the same way again gets its issue.
TRANSIENT='API rate limit exceeded|secondary rate limit|HTTP 429|429 Too Many Requests|failed to download import|ETIMEDOUT|ECONNRESET|EAI_AGAIN|Could not resolve host|502 Bad Gateway|503 Service Unavailable|504 Gateway Time-?out|TLS handshake timeout|socket hang up'
if [ "${run_attempt:-1}" -le "${CI_RERUNS:-2}" ] && printf '%s\n' "$clean" | grep -Eic "$TRANSIENT" >/dev/null; then
  cause="$(printf '%s\n' "$clean" | grep -Eio "$TRANSIENT" | awk 'NR <= 1')"
  if gh api --method POST "repos/${REPO}/actions/runs/${RUN_ID}/rerun-failed-jobs" >/dev/null 2>&1; then
    finish acted ci-transient-rerun "" "Run ${RUN_ID} failed on '${cause}', which no change fixes; re-ran its failed jobs (attempt ${run_attempt:-1})."
  fi
  echo "::warning::Run ${RUN_ID} failed on '${cause}', but its re-run was refused; opening an issue instead."
fi

where="\`${BRANCH}\`"
[ -z "${PR:-}" ] || where="pull request #${PR} into \`${BRANCH}\`"
carried=""
if [ "$BRANCH" != "$BASE_BRANCH" ]; then
  carried="
The failure is on ${where}, and what it is testing is what \`${BASE_BRANCH}\` carries into it. Fix it in \`${BASE_BRANCH}\`: a promotion is a snapshot and is not changed in place, and the next one carries the fix."
fi

title="CI fails on ${BRANCH}: ${failed_jobs}"
title="${title:0:200}"
body="${MARKER}
${BRANCH_MARKER}
<!-- ci-break-run: ${RUN_ID} -->
## Problem

CI fails on ${where} at \`${head_sha:0:8}\`: ${failed_jobs}. [The failed run](${url}).
${carried}

### What CI reported

~~~~text
${excerpt}
~~~~

## What to do

Make \`${BASE_BRANCH}\` build and pass CI again, with the smallest change that does it. The usual cause is two changes that each passed CI on their own and do not fit together now both have landed: a declaration added twice, a signature one changed and the other still calls. Keep what each change meant to do; do not revert either unless the two cannot be reconciled, and say so if they cannot.

## Acceptance criteria

- [ ] CI's required check passes on the pull request that carries the fix into \`${BASE_BRANCH}\`.
- [ ] None of the errors above is reported.
- [ ] No test is removed, skipped or weakened to get there."

number="$(gh api "repos/${REPO}/issues" -f title="$title" -f body="$body" --jq '.number')"
# Labelled after it is open, with the App token: a bot's label event is what routes implement,
# and an issue opened with its label would be one event the classifier skips.
if ! gh api "repos/${REPO}/issues/${number}/labels" -f "labels[]=${WORK_LABEL}" >/dev/null; then
  echo "::warning::Opened #${number} but could not label it ${WORK_LABEL}; add the label by hand to start it."
fi
finish acted fix-requested "$number" "Opened #${number} to fix the CI break in run ${RUN_ID} (${failed_jobs})."
