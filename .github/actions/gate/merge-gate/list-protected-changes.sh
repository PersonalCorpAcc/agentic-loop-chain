#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/list-protected-changes.sh. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Which files this pull request changes that the profile protects, compared against the
# merge base as it is now (FR-022, FR-083). The comparison is kept whole for the
# test-integrity check.
#
# Fails closed (FR-156). A comparison that cannot be read is not a pull request that changes
# nothing: a failed read lists one line saying so, which hands the pull request to a person
# exactly as a protected file does, and the comparison file is left empty so the
# test-integrity check reading it fails closed too. The script itself never fails on a read:
# a red step would leave `requires_review` unset, and unset reads as "no person needed".
#
# Environment: GH_TOKEN, REPO, PR, BASE, PROTECTED_FILES (an extended regular expression),
# HEAD_SHA (the head the subject job read; read here when absent), RUNNER_TEMP.
# Outputs: compare_file, files (one per line), unread (true when the changes could not be read).

set -euo pipefail
# Compared against the merge base as it is now, rather than read from the pull
# request's own file list (FR-083).
#
# A pull request keeps the base it was opened against. When the base branch's
# history moves -- a back-merge, a realignment, anything that is not a fast-forward
# of what it had -- `pulls/{n}/files` goes on answering from the old merge base,
# for ever: on a served repository on 18/09/2026 it reported 83 changed files where git said
# two, and neither a `synchronize` event nor twenty minutes shifted it. This rule
# decides whether a person must look at a change, so reading a stale list means
# handing over work nobody needed to do -- and, in the other direction, a rule that
# is wrong in one direction is not one anybody should trust in the other.
#
# The three-dot compare is computed when it is asked for, so it cannot go stale.
out="${GITHUB_OUTPUT:-/dev/stdout}"
# Kept whole for the test-integrity check, which reads each file's status and patch.
compare_file="${RUNNER_TEMP:-/tmp}/compare.json"
: >"$compare_file"
echo "compare_file=$compare_file" >>"$out"

unread=""
files=""
# The head the subject job assessed, so the comparison is of the commit the gate decides on.
head_sha="${HEAD_SHA:-}"
if [ -z "$head_sha" ]; then
  head_sha="$(gh pr view "$PR" --repo "$REPO" --json headRefOid --jq '.headRefOid' 2>/dev/null)" || head_sha=""
fi

if [ -z "$head_sha" ]; then
  unread="the pull request's head could not be read"
elif ! gh api "repos/$REPO/compare/${BASE}...${head_sha}" >"$compare_file"; then
  unread="the comparison of ${BASE} with ${head_sha} could not be read"
elif ! files="$(jq -r '.files[] | .filename, (.previous_filename // empty)' "$compare_file")"; then
  unread="the comparison of ${BASE} with ${head_sha} was not one this check can read"
fi

# The compare endpoint stops at 300 files and says so by giving exactly that many.
# Past it the pull request's own list is the only one available, stale or not, and a
# change that large is one a person should see anyway.
if [ -z "$unread" ] && [ "$(printf '%s\n' "$files" | grep -c .)" -ge 300 ]; then
  echo "::warning::PR #${PR} changes 300 files or more, which is the compare limit; falling back to the pull request's own file list."
  if ! gh api --paginate "repos/$REPO/pulls/$PR/files?per_page=100" | jq -s 'add' >"$compare_file"; then
    unread="the pull request's own file list could not be read past the compare limit"
  elif ! files="$(jq -r '.[] | .filename, (.previous_filename // empty)' "$compare_file")"; then
    unread="the pull request's own file list was not one this check can read"
  fi
fi

protected=""
if [ -z "$unread" ]; then
  # grep answers 1 for no match and 2 for an error, such as a pattern it cannot compile; only
  # the first means nothing is protected.
  status=0
  protected="$(printf '%s\n' "$files" | grep -E -- "$PROTECTED_FILES")" || status=$?
  if [ "$status" -gt 1 ]; then
    protected=""
    unread="the protected-file pattern could not be applied"
  fi
fi

if [ -n "$unread" ]; then
  # Empty, so the test-integrity check reads "no comparison" rather than a partial one.
  : >"$compare_file"
  protected="could not read which files this pull request changes (${unread}), so a person must check them"
  echo "::warning::PR #${PR}: ${protected}."
  echo "unread=true" >>"$out"
else
  echo "unread=false" >>"$out"
fi
{
  echo 'files<<EOF'
  printf '%s\n' "$protected"
  echo EOF
} >>"$out"
