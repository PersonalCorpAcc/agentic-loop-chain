#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/outcome/incomplete/classify-incomplete.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Why a worker's run ended without an outcome, as far as the run can tell (FR-087, FR-113).
# Shared by implement and refine, whose incomplete jobs decide what to do with the answer.
#
# Writes to GITHUB_OUTPUT:
#   minutes   how long the agent job ran, or -1 when it cannot be read (treat as long)
#   billing   true when the provider refused the account (no credit, bad key): never retried
#   transient true when the run ended on a temporary answer from the provider's edge
#   cause     runner-lost -- the job's runner was lost or shut down under it; transient -- the
#             provider's temporary answer; short -- it died early; none -- otherwise
#   kind      credits  -- the repository's daily AI-credit allowance stopped the agent starting
#             outage   -- the agent ran briefly and was not refused: what a provider outage
#                         looks like, and worth repeating. Also a run of any length whose
#                         last words are the provider's transient answer (see TRANSIENT below),
#                         or whose runner was lost: nothing was wrong with the work (009 FR-010)
#             billing  -- as above
#             final    -- anything else: a run that got this far will fail the same way again
#
# Reads: GH_TOKEN, REPO, RUN_ID, UNDER_MINUTES, REFUSAL_SIGNATURE, CREDITS_EXCEEDED.
set -euo pipefail

# The agent job belongs to this same run: a called workflow shares the caller's run id.
read -r job_id started finished <<<"$(gh api "repos/$REPO/actions/runs/$RUN_ID/jobs?per_page=100" \
  --jq '[.jobs[] | select(.name | endswith("agent"))] | last // empty
        | "\(.id // "") \(.started_at // "") \(.completed_at // "")"' 2>/dev/null || true)"
minutes=-1
if [ -n "${started:-}" ] && [ -n "${finished:-}" ]; then
  minutes=$(( ( $(date -u -d "$finished" +%s) - $(date -u -d "$started" +%s) ) / 60 ))
fi

# A failure the account caused is not an outage, and retrying it cannot work. The duration
# cannot tell them apart -- a refused request fails in about a minute, which is exactly what a
# short outage looks like -- so this asks the log what the provider actually said, in that
# provider's own words. The framework's own `http_400_response_error` and
# `inference_access_error` outputs were both false for a 400 carrying `billing_error`.
# A job log carries terminal colour codes, and a recent gh refuses to print such a response
# without --allow-escape-sequences: every read failed with that, which read as "not archived
# yet" and left no outcome at all (incident I-17). An older gh has no such flag.
log_flags=()
if gh api --help 2>&1 | grep -c -- '--allow-escape-sequences' >/dev/null; then log_flags=(--allow-escape-sequences); fi
# The job finished seconds ago and its log is archived a little later, so an empty read is
# asked again before it is taken as "nothing said".
log="$(mktemp)"
if [ -n "${job_id:-}" ]; then
  for wait in 0 10 20 30; do
    sleep "$wait"
    gh api "${log_flags[@]}" "repos/$REPO/actions/jobs/${job_id}/logs" > "$log" 2>/dev/null || true
    [ -s "$log" ] && break
  done
fi
tail -n "${TAIL_LINES:-200}" "$log" > "$log.tail"

# A temporary answer from the provider's edge, not from the provider: a Cloudflare challenge
# page ("Just a moment..."), an overloaded or 5xx status. The CLI can wrap it in its own words
# -- a served repository's #363, 22/11/2026: after fifteen minutes of good calls the claude CLI reported
# "Failed to authenticate. API Error: Just a moment..." with `authentication_failed`, which
# the refusal signature matches -- so this is asked first, and only of the log's last lines,
# where the run's ending is, rather than of tool output that quotes anything at all.
TRANSIENT='Just a moment\.\.\.|cf-chl|challenge-platform|overloaded_error|"api_error_status":5[0-9][0-9]|50[234] (Bad Gateway|Service Unavailable|Gateway Time-?out)'
transient=false
if grep -qE "$TRANSIENT" "$log.tail"; then transient=true; fi

# What the run said, without what GitHub echoed about the step: a job log prints each step's env
# indented under its timestamp, `REFUSAL_SIGNATURE: billing_error|credit balance is too low|...`
# among it, so the whole log matched its own pattern and every failed agent job read as "the
# provider refused" (Software Factory Manager #606, 02/12/2026: the agent never started, and the
# issue went to a person as out of credit with a working key).
grep -vE '^[^[:space:]]*Z[[:space:]]{2,}[A-Z][A-Z0-9_]*: ' "$log" | grep -v 'REFUSAL_SIGNATURE' > "$log.said" || true

billing=false
if [ "$transient" = false ] && [ -n "${REFUSAL_SIGNATURE:-}" ] && grep -qiE "${REFUSAL_SIGNATURE}" "$log.said"; then
  billing=true
fi

# The runner went away under the job: GitHub lost a self-hosted runner or shut it down. The job
# fails with no step failing, or says so in its last lines; the work is not at fault, so it is an
# outage however long it ran (009 FR-010).
RUNNER_LOST='The runner has received a shutdown signal|lost communication with the server|The self-hosted runner: .* lost|Runner .* did not respond'
runner_lost=false
if grep -qE "$RUNNER_LOST" "$log.tail"; then runner_lost=true; fi
if [ "$runner_lost" = false ] && [ -n "${job_id:-}" ]; then
  read -r conclusion failed_steps <<<"$(gh api "repos/$REPO/actions/jobs/${job_id}" \
    --jq '"\(.conclusion // "") \([.steps[]? | select(.conclusion == "failure")] | length)"' 2>/dev/null || true)"
  if [ "${conclusion:-}" = failure ] && [ "${failed_steps:-1}" = 0 ]; then runner_lost=true; fi
fi
rm -f "$log" "$log.tail"

if [ "${CREDITS_EXCEEDED:-false}" = true ]; then
  kind=credits
elif [ "$transient" = true ] || [ "$runner_lost" = true ]; then
  kind=outage
elif [ "$billing" = true ]; then
  kind=billing
elif [ "$minutes" -ge 0 ] && [ "$minutes" -lt "$UNDER_MINUTES" ]; then
  kind=outage
else
  kind=final
fi

cause=none
if [ "$runner_lost" = true ]; then cause=runner-lost
elif [ "$transient" = true ]; then cause=transient
elif [ "$kind" = outage ]; then cause=short
fi

{
  echo "minutes=$minutes"
  echo "billing=$billing"
  echo "transient=$transient"
  echo "cause=$cause"
  echo "kind=$kind"
} >> "$GITHUB_OUTPUT"
echo "agent job ran for ${minutes}m; transient=${transient}; runner lost=${runner_lost}; billing=${billing}; credits exceeded=${CREDITS_EXCEEDED:-false}; kind=${kind}"
