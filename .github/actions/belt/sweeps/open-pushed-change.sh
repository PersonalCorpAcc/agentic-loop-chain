#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/sweeps/open-pushed-change.sh. Profile digest: 80ad1671f90b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Work the agent pushed but no pull request carries (feature 009 FR-016). Implement pushes its
# branch and asks for the pull request in one safe output; when the second half fails, the branch
# is there, the issue still asks for implement, and the orphan restart implements it all over
# again. This opens the pull request instead, against the projected base, and records the link
# the way implement does.
#
# A branch qualifies only when every one of these holds:
#   - it is under the loop's branch stem and names an open issue that still carries IMPLEMENT_LABEL;
#   - no pull request has ever had it as its head: a closed one means somebody decided;
#   - its head commit was made by the loop (BOT_LOGIN or github-actions[bot]): a person's branch
#     under the same stem is not the loop's to publish (constitution 1.3.0);
#   - it is ahead of BASE_BRANCH, so there is a change to propose;
#   - its head commit is older than MIN_AGE_MINUTES, so a run still finishing is never raced.
# Anything unreadable skips the branch: unreadable is not "nothing there" (FR-150).
#
# Environment: REPO, GH_TOKEN (the App's, so the pull request starts CI), BRANCH_STEM,
# BASE_BRANCH, BOT_LOGIN, IMPLEMENT_LABEL, PR_PENDING_LABEL, MIN_AGE_MINUTES; NOW for tests.

set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
now="${NOW:-$(date -u +%s)}"
stem="${BRANCH_STEM:-agent/}"

if ! heads_with_pr="$(gh api "repos/$REPO/pulls?state=all&per_page=100" --paginate --jq '.[].head.ref')"; then
  echo "::warning::open-pushed-change: the pull requests could not be read; nothing is opened this sweep."
  exit 0
fi
if ! branches="$(gh api "repos/$REPO/git/matching-refs/heads/${stem}" --jq '.[] | [(.ref | sub("^refs/heads/"; "")), .object.sha] | @tsv')"; then
  echo "::warning::open-pushed-change: the loop's branches could not be read; nothing is opened this sweep."
  exit 0
fi

opened=0
while IFS=$'\t' read -r branch sha; do
  [ -n "$branch" ] || continue
  grep -qxF -- "$branch" <<<"$heads_with_pr" && continue
  issue="${branch#"$stem"}"
  issue="${issue%%[-/]*}"
  case "$issue" in '' | *[!0-9]*) continue ;; esac

  read -r state labelled title <<<"$(gh issue view "$issue" --repo "$REPO" --json state,labels,title \
    --jq "[.state, ([.labels[].name] | index(\"${IMPLEMENT_LABEL}\") != null), (.title | gsub(\"\\\\s+\"; \" \"))] | @tsv" 2>/dev/null || true)"
  if [ "${state:-}" != OPEN ] || [ "${labelled:-}" != true ]; then continue; fi

  read -r author committed <<<"$(gh api "repos/$REPO/commits/$sha" \
    --jq '"\(.author.login // .commit.author.name // "") \(.commit.committer.date // "")"' 2>/dev/null || true)"
  case "${author:-}" in "${BOT_LOGIN}" | "github-actions[bot]" | "${BOT_LOGIN%\[bot\]}" ) ;; *)
    echo "${branch}: its head commit is not the loop's (${author:-unreadable}); left for a person." ; continue ;;
  esac
  [ -n "${committed:-}" ] || continue
  age=$(( (now - $(date -u -d "$committed" +%s)) / 60 ))
  if [ "$age" -lt "${MIN_AGE_MINUTES:-90}" ]; then
    echo "${branch}: pushed ${age}m ago; a run may still be finishing, so it waits."
    continue
  fi
  ahead="$(gh api "repos/$REPO/compare/${BASE_BRANCH}...${sha}" --jq '.ahead_by' 2>/dev/null || echo 0)"
  [ "${ahead:-0}" -gt 0 ] || continue

  body="$(printf '<!-- implement-issue: %s -->\nThe implementing run pushed this branch for #%s and its pull request was never opened, so the loop opened it (feature 009). The issue says what it is for; the gate assesses it like any other.' "$issue" "$issue")"
  if ! url="$(gh pr create --repo "$REPO" --base "$BASE_BRANCH" --head "$branch" --title "[bot] ${title:-Implement #$issue}" --body "$body" 2>&1)"; then
    echo "::warning::${branch}: the pull request could not be opened: ${url}"
    continue
  fi
  pr="${url##*/}"
  echo "${branch}: opened pull request #${pr} for #${issue}, which its run pushed ${age}m ago and never proposed."
  REPO="$REPO" ISSUE_NUMBER="$issue" MARKER_KEY=implement-pr \
    COMMENT_BODY="<!-- implement-pr: ${pr} -->
Pull request #${pr} carries this issue's change (opened by the loop for a run that pushed and never proposed it)." \
    bash "$here/../../tracking/record-change-linkage/record-change-linkage.sh" ||
    echo "::warning::#${issue}: the link to #${pr} could not be recorded; the pull request's body still names it."
  [ -z "${PR_PENDING_LABEL:-}" ] || gh issue edit "$issue" --repo "$REPO" --add-label "$PR_PENDING_LABEL" >/dev/null 2>&1 ||
    echo "::warning::#${issue}: could not add ${PR_PENDING_LABEL}; #${pr} is open all the same."
  opened=$((opened + 1))
done <<<"$branches"
echo "open-pushed-change: ${opened} pull request(s) opened."
