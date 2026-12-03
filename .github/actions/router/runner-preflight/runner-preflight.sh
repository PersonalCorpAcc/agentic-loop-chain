#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/router/runner-preflight/runner-preflight.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Is there an online runner for every self-hosted tier the profile names? (FR-070, FR-058)
#
# A tier whose labels are all GitHub-hosted names has nothing to check. Organisation runners
# shared to this repository are not in the repository's runner list, so the organisation's is
# tried next, and an endpoint the token may not read makes the answer unverifiable rather than
# "offline": exit 0 with reason runner-unverifiable. An offline tier exits 1, in red, with
# reason runner-offline.
#
# Environment: GH_TOKEN, REPO, OWNER, TIER_AGENT, TIER_SLIM, TIER_CI (comma-separated labels,
# any may be empty), GITHUB_STEP_SUMMARY.
#
# The outcome line goes through record-outcome, which the job checks out beside this script, so
# it is an annotation like every other: it was a plain echo, and a collector reading annotations
# never saw runner-offline, the outcome that says the whole fleet is down (FR-173).

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
record() { OUTCOME="$1" REASON="$2" ROUTE=- SUBJECT=- DETAIL="$3" bash "${HERE}/../../outcome/record-outcome/record-outcome.sh"; }
hosted='^(ubuntu|windows|macos)-'
runners=""
source=""
for endpoint in "repos/$REPO/actions/runners" "orgs/$OWNER/actions/runners"; do
  if out="$(gh api --paginate "$endpoint" --jq '.runners[] | select(.status == "online") | [.labels[].name] | join(",")' 2>/dev/null)"; then
    source="$endpoint"
    runners="$out"
    [ -n "$runners" ] && break
  fi
done
offline=""
for tier in "agent=${TIER_AGENT:-}" "slim=${TIER_SLIM:-}" "ci=${TIER_CI:-}"; do
  name="${tier%%=*}"; labels="${tier#*=}"
  [ -n "$labels" ] || continue
  self_hosted=false
  for label in ${labels//,/ }; do
    printf '%s' "$label" | grep -Ec "$hosted" >/dev/null || self_hosted=true
  done
  [ "$self_hosted" = true ] || continue
  if [ -z "$source" ]; then
    record no-action runner-unverifiable "Neither the repository's nor the organisation's runner list could be read with this token, so whether the $name tier is online is not known."
    exit 0
  fi
  found=false
  while IFS= read -r have; do
    [ -n "$have" ] || continue
    ok=true
    for label in ${labels//,/ }; do
      case ",$have," in *",$label,"*) ;; *) ok=false ;; esac
    done
    [ "$ok" = true ] && found=true
  done <<<"$runners"
  [ "$found" = true ] || offline="$offline $name($labels)"
done
if [ -n "$offline" ]; then
  record failed runner-offline "No online runner carries every label of:$offline. Work routed to those tiers would queue with no runner to take it."
  exit 1
fi
record no-action runners-online "Every self-hosted tier has an online runner."
