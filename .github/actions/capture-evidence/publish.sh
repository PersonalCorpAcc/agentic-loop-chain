#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/capture-evidence/publish.sh. Profile digest: 2f3aa67d1219. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Publishes a pull request's evidence (feature 009 FR-027): the screenshots go to
# <EVIDENCE_PATH>/<pr>/ on the evidence branch, replacing an earlier capture of the same pull
# request, and one comment on the pull request links them. Runs with the App's token, apart from the
# capture, which reads only.
#
# The evidence branch is a branch of its own: it is refused if it is a stage, the branch point, a
# release branch or the default branch (constitution, Principle VI), so a profile typo cannot
# turn this into a write to the code.
#
# Environment: GH_TOKEN (the App's), REPO, PR, SERVER_URL, EVIDENCE_BRANCH, EVIDENCE_PATH,
# DENIED_BRANCHES (comma separated), SRC (the downloaded capture: manifest.json and the images).

set -euo pipefail

case ",${DENIED_BRANCHES:-}," in
  *",${EVIDENCE_BRANCH},"*)
    echo "::error::The evidence branch '${EVIDENCE_BRANCH}' is one the loop protects; set evidence.branch to a branch of its own."
    exit 1
    ;;
esac
case "$EVIDENCE_PATH" in /* | *..*) echo "::error::evidence.path '${EVIDENCE_PATH}' must be a relative path inside the branch."; exit 1 ;; esac
[ -f "$SRC/manifest.json" ] || { echo "No capture to publish."; exit 0; }

host="${SERVER_URL#https://}"
auth="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
work="$(mktemp -d)"
if git -c "http.extraheader=$auth" clone --quiet --depth 1 --branch "$EVIDENCE_BRANCH" "https://${host}/${REPO}.git" "$work" 2>/dev/null; then
  :
else
  # The first capture: the branch holds evidence and nothing else, so it starts with no history.
  git init --quiet "$work"
  git -C "$work" checkout --quiet --orphan "$EVIDENCE_BRANCH"
  git -C "$work" remote add origin "https://${host}/${REPO}.git"
fi

dest="${EVIDENCE_PATH%/}/${PR}"
rm -rf "${work:?}/${dest}"
mkdir -p "$work/$dest"
cp -R "$SRC"/. "$work/$dest/"
git -C "$work" add -A
if git -C "$work" diff --cached --quiet; then
  echo "The evidence for #${PR} is already published."
else
  git -C "$work" -c user.name="github-actions[bot]" -c user.email="github-actions[bot]@users.noreply.github.com" \
    commit --quiet -m "Evidence for #${PR}"
  git -C "$work" -c "http.extraheader=$auth" push --quiet origin "HEAD:refs/heads/${EVIDENCE_BRANCH}"
fi

base="${SERVER_URL}/${REPO}/blob/${EVIDENCE_BRANCH}/${dest}"
body="<!-- evidence -->
**Evidence** for this pull request, replayed from its verification plan in a headless browser with no model:
"
body="${body}$(jq -r --arg base "$base" '
  .[] | "\n**\(.slug)**: \(.status)\(if .error != "" then " (\(.error))" else "" end)"
  + (.shots | map("\n- [\(.capture)](\($base)/\(.file)): \(.expect)") | join(""))' "$SRC/manifest.json")"
gh pr comment "$PR" --repo "$REPO" --body "$body" >/dev/null
echo "Published the evidence for #${PR} to ${base}."
