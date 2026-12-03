#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/verification/runner-probe/write-probe-label.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The runner probe's label write (FR-059, 001 T139): one write with the App's token, the write
# every route makes first, so an App that is not installed here, or is installed without
# permission to write issues, is found by a person asking rather than by the first issue that
# goes nowhere. The label is the working label: created when the repository has none (the loop
# creates it on first use anyway), otherwise rewritten with the colour it already has, which
# changes nothing and still needs write access.
#
# Environment: GH_TOKEN (the App's token), REPO, LABEL.

set -euo pipefail

if [ -z "${GH_TOKEN:-}" ]; then
  echo "::error::No App token reached this step, so nothing was written; the step that mints it says why."
  exit 1
fi

encoded="$(jq -rn --arg label "$LABEL" '$label | @uri')"
if colour="$(gh api "repos/${REPO}/labels/${encoded}" --jq '.color' 2>/dev/null)"; then
  if ! gh api -X PATCH "repos/${REPO}/labels/${encoded}" -f "color=${colour}" >/dev/null; then
    echo "::error::The App's token may not write the label '${LABEL}': the App is not installed on ${REPO}, or is installed without write access to issues, so no route can claim work here."
    exit 1
  fi
  echo "::notice::The App's token rewrote the label '${LABEL}' unchanged, so it may write labels on ${REPO}."
else
  if ! gh api -X POST "repos/${REPO}/labels" -f "name=${LABEL}" -f "color=ededed" >/dev/null; then
    echo "::error::The App's token may not create the label '${LABEL}': the App is not installed on ${REPO}, or is installed without write access to issues, so no route can claim work here."
    exit 1
  fi
  echo "::notice::The App's token created the label '${LABEL}', so it may write labels on ${REPO}."
fi
