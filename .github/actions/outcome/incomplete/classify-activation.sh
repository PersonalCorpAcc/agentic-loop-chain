#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/outcome/incomplete/classify-activation.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Why did this run's activation fail: the repository's setup, or GitHub for a moment?
#
# A failed activation was always read as a setup fault and retried a day later (009 FR-011). But
# activation also fails when GitHub's own services hiccup: the artefact service answering an HTML
# page where JSON belongs ("Failed to FinalizeArtifact ... Unexpected token '<'"), a 5xx, a reset
# connection (Software Factory Manager #293, 02/12/2026). No setup change fixes that, and a day is
# a long wait for a retry that would have worked in a minute. So: the activation's failed steps
# are artefact steps only, or its log's last lines carry GitHub's transient answers -> outage, the
# short lane with its bounded attempts; anything else -> configuration.
#
# Reads: GH_TOKEN, REPO, RUN_ID. Writes kind=outage|configuration to GITHUB_OUTPUT.
set -euo pipefail

out="${GITHUB_OUTPUT:-/dev/stdout}"
TRANSIENT='Failed to FinalizeArtifact|Failed to make request after [0-9]+ attempts|Unexpected token .<.|is not valid JSON|50[234] (Bad Gateway|Service Unavailable|Gateway Time-?out)|ECONNRESET|ETIMEDOUT|socket hang up|secondary rate limit'

kind=configuration
# shellcheck disable=SC2016 # $failed is a jq variable, not a shell one
read -r job_id failed artefact_only <<<"$(gh api "repos/$REPO/actions/runs/$RUN_ID/jobs?per_page=100" \
  --jq '[.jobs[] | select(.name == "activation")] | last // empty
        | [.steps[]? | select(.conclusion == "failure") | .name] as $failed
        | "\(.id) \($failed | length) \(($failed | length) > 0 and ($failed | all(test("artifact|artefact"; "i"))))"' 2>/dev/null || true)"

if [ "${artefact_only:-false}" = true ]; then
  kind=outage
  echo "Activation failed only in an artefact step, which is GitHub's service, not this repository's setup."
elif [ -n "${job_id:-}" ]; then
  log_flags=()
  if gh api --help 2>&1 | grep -c -- '--allow-escape-sequences' >/dev/null; then log_flags=(--allow-escape-sequences); fi
  if gh api "${log_flags[@]}" "repos/$REPO/actions/jobs/${job_id}/logs" 2>/dev/null | tail -n "${TAIL_LINES:-80}" | grep -cE "$TRANSIENT" >/dev/null; then
    kind=outage
    echo "Activation's last lines carry a transient answer from GitHub, not a setup fault."
  fi
fi
echo "kind=$kind" >>"$out"
echo "Activation failure: ${kind} (${failed:-?} failed step(s))."
