#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/refine/measure-issue-size/measure-issue-size.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# How big is this issue? (feature 009 FR-019)
#
# One measure, read by refine's guard and by the audit's filing, so the two can never disagree
# about what "too big" means: the body's bytes and its work units, against the profile's
# `limits.issueMaxBytes` and `limits.issueMaxWorkUnits`. A limit of 0 is off, and both are off by
# default, so an install whose profile does not ask measures and decides nothing new.
#
# A work unit is what refine's prompt already calls one: each top-level item of a list in the
# body (a bullet or a numbered line with no indentation), outside fenced code; a body with no
# list is one unit, and an empty body none. Bytes are counted with carriage returns removed, so
# the same text measures the same whichever way it was typed.
#
# A body that cannot be read while a limit is on is oversize, with the reason: an unmeasured
# issue is never waved through as a small one. The step itself never goes red.
#
# Environment:
#   CONTEXT_FILE     a JSON file with the issue under `.body` (load-issue-context writes one), or
#   ISSUE_NUMBER     the issue to read with gh, with GH_TOKEN and REPO (or GITHUB_REPOSITORY)
#   MAX_BYTES        limits.issueMaxBytes, 0 for off (default 0)
#   MAX_WORK_UNITS   limits.issueMaxWorkUnits, 0 for off (default 0)
#   OUTPUT_PATH      optional: where to write the measure as JSON for an agent to read
# Outputs: bytes, work-units, oversize (true|false), reason.

set -uo pipefail

MAX_BYTES="${MAX_BYTES:-0}"
MAX_WORK_UNITS="${MAX_WORK_UNITS:-0}"
REPO="${REPO:-${GITHUB_REPOSITORY:-}}"
OUT="${GITHUB_OUTPUT:-/dev/stdout}"

reasons=()
measured=true
body=""

if [ -n "${CONTEXT_FILE:-}" ]; then
  if ! body="$(jq -j '.body // ""' "$CONTEXT_FILE" 2>/dev/null)"; then
    measured=false
    reasons+=("the issue context ${CONTEXT_FILE} could not be read")
  fi
elif [ -n "${ISSUE_NUMBER:-}" ]; then
  if ! body="$(gh api "repos/${REPO}/issues/${ISSUE_NUMBER}" --jq '.body // ""')"; then
    measured=false
    reasons+=("issue #${ISSUE_NUMBER} could not be read")
  fi
else
  measured=false
  reasons+=("no issue was given to measure")
fi

body="$(printf '%s' "$body" | tr -d '\r')"
bytes="$(printf '%s' "$body" | wc -c | tr -d '[:space:]')"
if [ "$bytes" -eq 0 ]; then
  units=0
else
  units="$(printf '%s\n' "$body" | awk '
    /^[[:space:]]*(```|~~~)/ { fenced = !fenced; next }
    !fenced && /^([-*+]|[0-9]+[.)])[[:space:]]+[^[:space:]]/ { n++ }
    END { print n + 0 }')"
  [ "$units" -eq 0 ] && units=1
fi

oversize=false
limits_on=false
for limit in "$MAX_BYTES" "$MAX_WORK_UNITS"; do
  if ! [[ "$limit" =~ ^[0-9]+$ ]]; then
    oversize=true
    reasons+=("a limit is not a whole number: \"${limit}\"")
  elif [ "$limit" -gt 0 ]; then
    limits_on=true
  fi
done

if [ "$limits_on" = true ] && [ "$measured" = false ]; then
  oversize=true
elif [ "$measured" = true ]; then
  if [[ "$MAX_BYTES" =~ ^[0-9]+$ ]] && [ "$MAX_BYTES" -gt 0 ] && [ "$bytes" -gt "$MAX_BYTES" ]; then
    oversize=true
    reasons+=("${bytes} bytes, over the limit of ${MAX_BYTES}")
  fi
  if [[ "$MAX_WORK_UNITS" =~ ^[0-9]+$ ]] && [ "$MAX_WORK_UNITS" -gt 0 ] && [ "$units" -gt "$MAX_WORK_UNITS" ]; then
    oversize=true
    reasons+=("${units} work units, over the limit of ${MAX_WORK_UNITS}")
  fi
fi

if [ "${#reasons[@]}" -eq 0 ]; then
  if [ "$limits_on" = true ]; then
    reason="${bytes} bytes and ${units} work units, within the limits"
  else
    reason="${bytes} bytes and ${units} work units; no size limit is set"
  fi
else
  reason="$(IFS=';'; printf '%s' "${reasons[*]}" | sed 's/;/; /g')"
fi

{
  echo "bytes=${bytes}"
  echo "work-units=${units}"
  echo "oversize=${oversize}"
  echo "reason=${reason}"
} >> "$OUT"

if [ -n "${OUTPUT_PATH:-}" ]; then
  mkdir -p "$(dirname "$OUTPUT_PATH")"
  jq -n --argjson bytes "$bytes" --argjson units "$units" --arg maxBytes "$MAX_BYTES" --arg maxUnits "$MAX_WORK_UNITS" \
    --argjson oversize "$oversize" --arg reason "$reason" \
    '{bytes: $bytes, workUnits: $units, maxBytes: $maxBytes, maxWorkUnits: $maxUnits, oversize: $oversize, reason: $reason}' > "$OUTPUT_PATH"
fi

echo "Issue size: ${reason}. Oversize: ${oversize}."
exit 0
