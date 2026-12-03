#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/release/cut-release/tag-release-commit.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Tag a merged release pull request (feature 009 FR-024, FR-025). The router's `release-tag` job
# runs this when a pull request from `release-version/v<version>` merges.
#
# Trusted logic over untrusted input (constitution Principle VI): it acts only on a merged pull
# request the App opened, whose head and marker name the same version, and the only ref it ever
# writes is that version's own tag, pointed at the merge commit.
#
#   - The manifest at the merge commit must say the version (read-version.sh), unless the version
#     source is the tag itself.
#   - A tag that already exists on the merge commit is success: a re-run changes nothing. On any
#     other commit it is a refusal naming both, never a move.
#   - The notes are the pull request's body without its markers.
#   - DEPLOY_WORKFLOW, when set, is dispatched on the new tag; a refused dispatch is recorded,
#     never silent.
#
# Environment: GH_TOKEN (the App's), REPO, PR, BOT_LOGIN, VERSION_SOURCE, DEPLOY_WORKFLOW (may be
# empty). Run from a checkout with history: the merge commit is checked out to read the manifest.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
record() {
  OUTCOME="$1" ROUTE=release SUBJECT="$2" REASON="$3" DETAIL="$4" bash "$here/../../outcome/record-outcome/record-outcome.sh" ||
    echo "::warning::release-tag: could not record the outcome ($3)."
}
refuse() {
  record failed "#${PR}" invalid-input "$1"
  echo "::error::$1" >&2
  exit 1
}

prefix="release-version/v"
read -r merged head author merge_sha <<<"$(gh api "repos/$REPO/pulls/$PR" \
  --jq '"\(.merged) \(.head.ref) \(.user.login) \(.merge_commit_sha // "")"')"
[ "$merged" = true ] || refuse "Pull request #${PR} is not merged; nothing is tagged."
[ "$author" = "$BOT_LOGIN" ] || refuse "Pull request #${PR} was opened by ${author}, not by ${BOT_LOGIN}; only the loop's own release pull request is tagged."
case "$head" in "$prefix"*) ;; *) refuse "Pull request #${PR} comes from ${head}, not from a ${prefix}<version> branch." ;; esac
version="${head#"$prefix"}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$ ]] || refuse "'${version}' in ${head} is not a version."
tag="v${version}"
[[ "$merge_sha" =~ ^[0-9a-f]{40}$ ]] || refuse "Pull request #${PR} has no merge commit to tag."

body="$(gh api "repos/$REPO/pulls/$PR" --jq '.body // ""')"
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"
marker_has release-version "$tag" <<<"$body" ||
  refuse "Pull request #${PR} does not carry the marker for ${tag}; its body was changed or it is not a release pull request."

if [ "${VERSION_SOURCE:-}" != git-tag ] && [ "${VERSION_SOURCE:-}" != none ]; then
  git -c advice.detachedHead=false checkout -q "$merge_sha"
  wanted="$version"
  # shellcheck source=SCRIPTDIR/read-version.sh
  source "$here/read-version.sh"
  # read_version sets `version` from the manifest; the release's own version is put back after.
  read_version
  manifest="$version"
  version="$wanted"
  [ "$manifest" = "$version" ] || refuse "The manifest at ${merge_sha:0:7} says ${manifest}, not ${version}; ${tag} is not created."
fi

existing="$(gh api "repos/$REPO/git/ref/tags/${tag}" --jq '.object.sha' 2>/dev/null || true)"
if [ -n "$existing" ]; then
  if [ "$existing" != "$merge_sha" ]; then
    refuse "${tag} already exists on ${existing:0:7}, not on the release's merge commit ${merge_sha:0:7}; it is not moved."
  fi
  echo "${tag} is already on ${merge_sha:0:7}."
  tagged=already
else
  gh api "repos/$REPO/git/refs" --method POST -f "ref=refs/tags/${tag}" -f "sha=${merge_sha}" >/dev/null ||
    refuse "The forge refused creating ${tag} on ${merge_sha:0:7}."
  echo "Tagged ${merge_sha:0:7} as ${tag}."
  tagged=created
fi

notes="$(mktemp)"
grep -vE '^[[:space:]]*<!--.*-->[[:space:]]*$' <<<"$body" >"$notes" || true
if gh release view "$tag" --repo "$REPO" >/dev/null 2>&1; then
  gh release edit "$tag" --repo "$REPO" --title "$tag" --notes-file "$notes" >/dev/null ||
    echo "::warning::The release notes for ${tag} could not be updated."
else
  gh release create "$tag" --repo "$REPO" --title "$tag" --notes-file "$notes" --verify-tag >/dev/null ||
    echo "::warning::The release for ${tag} could not be published; the tag stands."
fi

if [ -n "${DEPLOY_WORKFLOW:-}" ]; then
  if gh api "repos/$REPO/actions/workflows/${DEPLOY_WORKFLOW}/dispatches" --method POST -f "ref=${tag}" >/dev/null; then
    record acted "$tag" dispatched "Tagged ${tag} and started ${DEPLOY_WORKFLOW} on it."
  else
    record failed "$tag" dispatch-refused "Tagged ${tag}, but the forge refused starting ${DEPLOY_WORKFLOW} on it: check the workflow exists on ${tag} and accepts workflow_dispatch."
    exit 1
  fi
elif [ "$tagged" = already ]; then
  record no-action "$tag" already-present "${tag} was already on the release's merge commit."
else
  record acted "$tag" acted "Tagged ${tag} and published its notes."
fi
