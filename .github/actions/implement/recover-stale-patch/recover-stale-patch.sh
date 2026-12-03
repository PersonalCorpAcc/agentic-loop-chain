#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/implement/recover-stale-patch/recover-stale-patch.sh. Profile digest: 80ad1671f90b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Work the agent finished and the framework could not publish (feature 009 FR-017). gh-aw keeps
# the agent's change as a format-patch (`aw-*.patch`) in the run's agent artefact and applies it
# in its safe-outputs job; when the branch point moved under the run and the patch no longer
# applied, that job failed, no pull request was opened, and the change was lost with the run.
#
# This applies the same patch three-way onto the branch point as it is now, which resolves a move
# that does not touch the same lines, pushes it under this run's own branch name with the App, and
# opens the pull request against the base the way implement would. A real conflict is aborted,
# nothing is pushed, and the issue goes to a person with the patch's location: an agent job never
# rewrites history, and this job writes only a new branch of this run's own (Principle III, VI).
#
# Skips when the artefact holds no patch, or when a branch under this run's prefix was pushed after
# all: the open-pushed-change sweep opens that one (FR-016).
#
# Environment: GH_TOKEN (the App's), REPO, GITHUB_SERVER_URL, GITHUB_REPOSITORY, ISSUE_NUMBER,
# RUN_URL, PATCH_DIR (where the agent artefact was downloaded), BRANCH (the branch to write, already
# through guard-branch-write), PUSHED_PREFIX (this run's branch prefix), BRANCH_POINT, BASE_BRANCH,
# WORKING_LABEL, IMPLEMENT_LABEL, REVIEW_LABEL, PR_PENDING_LABEL; REMOTE_URL for tests.
# Outputs: result (none, pushed, opened or conflict), pr.

set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/../../lib/git-auth/app-git-auth.sh
. "$here/../../lib/git-auth/app-git-auth.sh"
out="${GITHUB_OUTPUT:-/dev/stdout}"
finish() {
  echo "result=$1" >>"$out"
  echo "pr=${2:-}" >>"$out"
  exit 0
}

patch="$(find "${PATCH_DIR:-agent-artifact}" -type f -name 'aw-*.patch' 2>/dev/null | sort | head -n 1)"
if [ -z "$patch" ] || [ ! -s "$patch" ]; then
  echo "The agent artefact holds no patch; there is nothing to recover."
  finish none
fi

app_git_auth
if [ -n "$(git ls-remote --heads origin "${PUSHED_PREFIX}*" 2>/dev/null || true)" ]; then
  echo "A branch under ${PUSHED_PREFIX} was pushed; the open-pushed-change sweep opens its pull request."
  finish pushed
fi

git fetch --quiet origin "+refs/heads/${BRANCH_POINT}:refs/remotes/origin/${BRANCH_POINT}"
git switch --quiet -C "$BRANCH" "origin/${BRANCH_POINT}"
if ! git am --3way --quiet "$patch"; then
  git am --abort || true
  echo "The patch does not apply to ${BRANCH_POINT} as it is now, even three-way; handing it to a person."
  gh issue comment "$ISSUE_NUMBER" --repo "$REPO" --body "<!-- implement-patch-conflict -->
The implementing run finished its change, but it could not be published: \`${BRANCH_POINT}\` moved while it ran, and the change conflicts with what landed there. Nothing was pushed. The change is the \`aw-*.patch\` file in the run's agent artefact; apply it by hand, or add \`${IMPLEMENT_LABEL}\` again to implement the issue afresh.
[View this workflow run](${RUN_URL})" >/dev/null 2>&1 || echo "::warning::#${ISSUE_NUMBER}: could not say why; the review label still hands it over."
  gh issue edit "$ISSUE_NUMBER" --repo "$REPO" --add-label "$REVIEW_LABEL" \
    --remove-label "$WORKING_LABEL" --remove-label "$IMPLEMENT_LABEL" >/dev/null 2>&1 ||
    echo "::warning::#${ISSUE_NUMBER}: could not hand it to a person with ${REVIEW_LABEL}."
  finish conflict
fi

# A new ref: the lease with no expected value refuses to overwrite one that appeared meanwhile.
git push --quiet --force-with-lease="refs/heads/${BRANCH}:" origin "HEAD:refs/heads/${BRANCH}"
title="$(gh issue view "$ISSUE_NUMBER" --repo "$REPO" --json title --jq '.title' 2>/dev/null || echo "Implement #${ISSUE_NUMBER}")"
# The backticks in the format are Markdown, not command substitution.
# shellcheck disable=SC2016
body="$(printf '<!-- implement-issue: %s -->\nThe implementing run for #%s finished this change, and it could not be published because `%s` moved while the run worked. The loop applied it three-way onto `%s` as it is now (feature 009). The issue says what it is for; the gate assesses it like any other.\n\n[The run](%s)' \
  "$ISSUE_NUMBER" "$ISSUE_NUMBER" "$BRANCH_POINT" "$BRANCH_POINT" "$RUN_URL")"
if ! url="$(gh pr create --repo "$REPO" --base "$BASE_BRANCH" --head "$BRANCH" --title "[bot] ${title}" --body "$body" 2>&1)"; then
  echo "::warning::The change is on ${BRANCH}, and its pull request could not be opened (${url}); the open-pushed-change sweep opens it."
  finish pushed
fi
pr="${url##*/}"
echo "Recovered the change onto ${BRANCH} and opened #${pr} against ${BASE_BRANCH}."
REPO="$REPO" ISSUE_NUMBER="$ISSUE_NUMBER" MARKER_KEY=implement-pr \
  COMMENT_BODY="<!-- implement-pr: ${pr} -->
Pull request #${pr} carries this issue's change (recovered by the loop after its run could not publish it)." \
  bash "$here/../../tracking/record-change-linkage/record-change-linkage.sh" ||
  echo "::warning::#${ISSUE_NUMBER}: the link to #${pr} could not be recorded; the pull request's body still names it."
gh issue edit "$ISSUE_NUMBER" --repo "$REPO" --add-label "$PR_PENDING_LABEL" --remove-label "$WORKING_LABEL" >/dev/null 2>&1 ||
  echo "::warning::#${ISSUE_NUMBER}: could not move it to ${PR_PENDING_LABEL}; #${pr} is open all the same."
finish opened "$pr"
