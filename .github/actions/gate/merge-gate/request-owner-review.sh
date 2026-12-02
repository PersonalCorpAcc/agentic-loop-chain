#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/request-owner-review.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Asks the owners of a pull request's owner paths to review it (feature 009 FR-004). The pull
# request is already handed to a person by the review label; this names which people. A request
# the forge refuses (an owner without access, a team the App cannot see) is reported and skipped,
# never fatal: who to ask refines the hand-over, it is not the hand-over.
#
# Environment: GH_TOKEN, REPO, PR, OWNERS (space separated, as CODEOWNERS writes them:
# `@user`, `@org/team`; an email address cannot be requested and is skipped).

set -euo pipefail
requested=0
for owner in ${OWNERS:-}; do
  case "$owner" in
    @*) reviewer="${owner#@}" ;;
    *) echo "Skipping ${owner}: only a user or a team can be asked to review."; continue ;;
  esac
  if gh pr edit "$PR" --repo "$REPO" --add-reviewer "$reviewer" >/dev/null 2>&1; then
    requested=$((requested + 1))
  else
    echo "::warning::PR #${PR}: the forge did not accept ${owner} as a reviewer; the review label still hands it to a person."
  fi
done
echo "Asked ${requested} owner(s) to review PR #${PR}."
