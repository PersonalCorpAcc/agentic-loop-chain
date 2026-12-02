#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/release/cut-release/open-release-pull-request.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# A release as a pull request (feature 009 FR-024): the version bump goes to the base through
# review and the gate like any other change, instead of a push to the base the base's rules may
# refuse. `tag-release-commit.sh` tags the merge when it lands.
#
# The branch is `release-version/v<version>`, the title `chore(release): v<version>`, and the body
# carries `<!-- release-version: v<version> -->` and the notes. Re-run for the same version, it
# moves its own branch (with lease) and updates its own open pull request; it never touches
# another branch. Opened with the App's token, because a pull request the workflow token opens
# starts no CI (research R14).
#
# Environment: NEW_VERSION, BASE, GH_TOKEN, GIT_AUTHOR_NAME, GIT_AUTHOR_EMAIL, GITHUB_SERVER_URL,
# GITHUB_REPOSITORY, NOTES_FILE (default /tmp/release-notes.md); REMOTE_URL for tests.
# Outputs: pr (its number).

set -euo pipefail

[[ "${NEW_VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$ ]] || { echo "::error::'${NEW_VERSION:-}' is not a version." >&2; exit 1; }
[ -n "${BASE:-}" ] || { echo "::error::No base branch to open the release against." >&2; exit 1; }

branch="release-version/v${NEW_VERSION}"
marker="<!-- release-version: v${NEW_VERSION} -->"
notes="${NOTES_FILE:-/tmp/release-notes.md}"

git config user.name "$GIT_AUTHOR_NAME"
git config user.email "$GIT_AUTHOR_EMAIL"
# shellcheck source=SCRIPTDIR/../../lib/git-auth/app-git-auth.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/git-auth/app-git-auth.sh"
app_git_auth

git switch -q -C "$branch"
# A version read from the tag stages nothing; the pull request still needs a commit to carry.
git commit -q --allow-empty -m "chore(release): v${NEW_VERSION}"

# The lease names what the branch was, or that it must not exist yet: a re-run moves only a
# branch this script made.
lease="$(git ls-remote --heads origin "$branch" | cut -f1)"
git push -q --force-with-lease="refs/heads/${branch}:${lease}" origin "HEAD:refs/heads/${branch}"

body="$(mktemp)"
{
  echo "$marker"
  echo
  if [ -s "$notes" ]; then cat "$notes"; else echo "Release v${NEW_VERSION}."; fi
} >"$body"

title="chore(release): v${NEW_VERSION}"
existing="$(gh pr list --repo "$GITHUB_REPOSITORY" --head "$branch" --base "$BASE" --state open --json number --jq '.[0].number // empty')"
if [ -n "$existing" ]; then
  gh pr edit "$existing" --repo "$GITHUB_REPOSITORY" --title "$title" --body-file "$body" >/dev/null
  pr="$existing"
  echo "Updated release pull request #${pr} for v${NEW_VERSION}."
else
  url="$(gh pr create --repo "$GITHUB_REPOSITORY" --base "$BASE" --head "$branch" --title "$title" --body-file "$body")"
  pr="${url##*/}"
  echo "Opened release pull request #${pr} for v${NEW_VERSION}."
fi
echo "pr=${pr}" >>"${GITHUB_OUTPUT:-/dev/stdout}"
