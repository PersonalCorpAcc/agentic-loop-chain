#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/decide-person-review.sh. Profile digest: 80ad1671f90b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# A protected file, a test-integrity finding (007 X06), a high change reach (009 FR-005) or a
# code-rules finding (009 FR-006) hands the pull request to a person. Each reason is one line of
# what the person is told.
#
# Environment: PROTECTED, FINDINGS, REACH_SIGNALS, CODE_RULES (each one per line, may be empty),
# REACH_HIGH (`true` for a high reach; anything else is not).
# Outputs: requires_review, files (the reasons, one per line).

set -euo pipefail
reach=""
[ "${REACH_HIGH:-}" = true ] && reach="${REACH_SIGNALS:-change reach: high}"
listed=$(printf '%s\n' "${PROTECTED:-}" "${FINDINGS:-}" "$reach" "${CODE_RULES:-}" | grep -v '^$' || true)
if [ -n "$listed" ]; then
  echo "requires_review=true" >> "$GITHUB_OUTPUT"
  {
    echo 'files<<EOF'
    printf '%s\n' "$listed"
    echo EOF
  } >> "$GITHUB_OUTPUT"
else
  echo "requires_review=false" >> "$GITHUB_OUTPUT"
  echo "files=" >> "$GITHUB_OUTPUT"
fi
