#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/deploy-watch/deploy-watch.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The deploy watch (feature 008): is each environment's latest deployment healthy?
#
# Read from the forge's deployments, which every common host reports to: Railway, Vercel,
# Netlify, Render, Azure Static Web Apps, and anything deployed from GitHub Actions or Azure
# Pipelines with a deployment step. So one reader serves every provider. An environment is wrong
# when its latest deployment
#   - failed (state failure or error),
#   - is stalled (queued, pending or in progress for longer than DEPLOY_STALL_MINUTES),
#   - never started for the deploy branch's head (older than DEPLOY_EXPECT_MINUTES; 0 skips this),
#   - or the health URL does not answer.
# Each wrong environment has one App-authored issue, labelled for a person and updated in place
# rather than commented on every hour; it is closed when the environment is healthy again.
#
# Reads: REPO, GH_TOKEN, BOT_LOGIN, DEPLOY_ENVIRONMENTS (comma-separated), DEPLOY_BRANCH,
#        DEPLOY_STALL_MINUTES, DEPLOY_EXPECT_MINUTES, DEPLOY_HEALTH_URL, REVIEW_LABEL, NOW (tests).
set -euo pipefail
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"

: "${REPO:?deploy-watch: REPO is required}"
now="${NOW:-$(date -u +%s)}"
stall="${DEPLOY_STALL_MINUTES:-30}"
expect="${DEPLOY_EXPECT_MINUTES:-60}"
branch="${DEPLOY_BRANCH:-}"
# Absent, the repository's default branch (008 FR-002); the installer already names the release
# stage under a chain. An unreadable answer leaves it empty, which skips the head check.
if [ -z "$branch" ]; then
  branch="$(gh api "repos/$REPO" --jq '.default_branch // empty' 2>/dev/null || true)"
  [ -n "$branch" ] || echo "::warning::deploy-watch: could not read the default branch; the branch-head check is skipped."
fi
review="${REVIEW_LABEL:-review}"
loop_app="${BOT_LOGIN:-}"

# Every outcome line through record-outcome, the one writer of the closed reason list (FR-058).
record() {
  OUTCOME="$1" ROUTE=deploy-watch SUBJECT="$2" REASON="$3" DETAIL="$4"     bash "$(dirname "${BASH_SOURCE[0]}")/../../outcome/record-outcome/record-outcome.sh" ||
    echo "::warning::deploy-watch: could not record the outcome ($3)."
}

minutes_since() { echo $(( (now - $(date -u -d "$1" +%s)) / 60 )); }

# The open deploy-break issue for one environment, written by the App or the workflow token.
open_issue() {
  gh api "repos/$REPO/issues?state=open&per_page=100" --paginate \
    --jq "${MARKERS_JQ} .[] | select(.pull_request == null)
      | select((.user.login // \"\") == \"${loop_app}\" or (.user.login // \"\") == \"github-actions[bot]\")
      | select((.body // \"\") | marker_has(\"deploy-break\"; \"$1\")) | .number" | awk 'NR <= 1'
}

IFS=',' read -r -a environments <<<"${DEPLOY_ENVIRONMENTS:-}"
[ "${#environments[@]}" -gt 0 ] || { echo "No deploy environments configured; nothing to watch."; exit 0; }

for environment in "${environments[@]}"; do
  environment="$(printf '%s' "$environment" | sed 's/^ *//; s/ *$//')"
  [ -n "$environment" ] || continue
  enc="$(jq -rn --arg e "$environment" '$e | @uri')"

  read_error="$(mktemp)"
  if ! latest="$(gh api "repos/$REPO/deployments?environment=$enc&per_page=1" --jq '.[0] | select(. != null) | [.id, .sha, .created_at] | @tsv' 2>"$read_error")"; then
    # A refusal is not a blip: the App was never granted Deployments (read), and "looking again
    # next sweep" hid that on every hourly sweep for days (01/12/2026). Name it, once per sweep.
    if grep -qiE "HTTP 403|not accessible by integration" "$read_error"; then
      record failed "$environment" credential-refused "The App's token was refused reading the deployments of '$environment': grant the App the Deployments (read) permission, and accept it on this repository's installation."
    else
      echo "::warning::deploy-watch: the deployments of '$environment' could not be read; looking again next sweep."
    fi
    rm -f "$read_error"
    continue
  fi
  rm -f "$read_error"

  reason=""
  detail=""
  link=""
  if [ -z "$latest" ]; then
    echo "'$environment' has no deployment on record yet."
  else
    IFS=$'\t' read -r deployment sha created <<<"$latest"
    if ! status="$(gh api "repos/$REPO/deployments/$deployment/statuses?per_page=1" --jq '.[0] | select(. != null) | [.state, .created_at, (.log_url // .target_url // .environment_url // "")] | @tsv')"; then
      echo "::warning::deploy-watch: the status of deployment $deployment could not be read; looking again next sweep."
      continue
    fi
    state="pending"; since="$created"
    [ -z "$status" ] || IFS=$'\t' read -r state since link <<<"$status"
    case "$state" in
      failure | error)
        reason="deploy-failed"
        detail="The latest deployment of \`${sha:0:7}\` to **$environment** ended in \`$state\`." ;;
      queued | pending | in_progress)
        age="$(minutes_since "$since")"
        if [ "$age" -ge "$stall" ]; then
          reason="deploy-stalled"
          detail="The latest deployment of \`${sha:0:7}\` to **$environment** has been \`$state\` for ${age} minutes (the limit is ${stall})."
        fi ;;
    esac

    # The deploy branch's head should have a deployment of its own once it has had time to start.
    if [ -z "$reason" ] && [ -n "$branch" ] && [ "$expect" -gt 0 ]; then
      head="$(gh api "repos/$REPO/commits/$branch" --jq '[.sha, .commit.committer.date] | @tsv' 2>/dev/null || true)"
      if [ -n "$head" ]; then
        IFS=$'\t' read -r head_sha head_date <<<"$head"
        if [ "$head_sha" != "$sha" ] && [ "$(minutes_since "$head_date")" -ge "$expect" ] &&
          [ -z "$(gh api "repos/$REPO/deployments?environment=$enc&sha=$head_sha&per_page=1" --jq '.[0].id // empty' 2>/dev/null || true)" ]; then
          reason="deploy-missing"
          detail="\`$branch\` is at \`${head_sha:0:7}\` since $head_date, and **$environment** still runs \`${sha:0:7}\`: no deployment of the head has started in ${expect} minutes."
        fi
      fi
    fi
  fi

  if [ -z "$reason" ] && [ -n "${DEPLOY_HEALTH_URL:-}" ]; then
    if ! curl -fsS -o /dev/null -m 20 "$DEPLOY_HEALTH_URL" 2>/dev/null; then
      reason="deploy-unhealthy"
      detail="**$environment** is deployed, but its health URL ${DEPLOY_HEALTH_URL} did not answer successfully within 20 seconds."
    fi
  fi

  issue="$(open_issue "$environment" || true)"
  if [ -z "$reason" ]; then
    echo "'$environment' is healthy."
    if [ -n "$issue" ]; then
      gh issue close "$issue" --repo "$REPO" --comment "**$environment** is healthy again; closing." >/dev/null ||
        echo "::warning::deploy-watch: could not close #$issue."
      record acted "#$issue" deploy-recovered "$environment is healthy again."
    fi
    continue
  fi

  body="<!-- deploy-break: $environment -->
$detail
${link:+
Provider log: $link
}
Checked $(date -u -d "@$now" +%Y-%m-%dT%H:%MZ). This issue is updated in place while the problem lasts and closed when **$environment** is healthy again. The deploy watch does not change a deployment: redeploy or fix the cause, then the next sweep closes it."
  if [ -n "$issue" ]; then
    gh issue edit "$issue" --repo "$REPO" --body "$body" >/dev/null || echo "::warning::deploy-watch: could not update #$issue."
    record handed-to-human "#$issue" "$reason" "$environment: still wrong."
  elif number="$(gh issue create --repo "$REPO" --title "Deployment problem: $environment" --body "$body" --label "$review" | sed -n 's#.*/issues/\([0-9]*\)$#\1#p')"; then
    record handed-to-human "#${number}" "$reason" "$environment: $(printf '%s' "$detail" | tr -d '`*')"
  else
    echo "::warning::deploy-watch: could not open an issue for '$environment' ($reason)."
  fi
done
