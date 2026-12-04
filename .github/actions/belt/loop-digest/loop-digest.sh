#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/loop-digest/loop-digest.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The loop digest (feature 009 US3, FR-022, FR-023): the one place a person looks.
#
# One App-authored issue, marked `<!-- loop-digest -->`, rewritten in place from the markers and
# labels the loop already writes, with five sections:
#   - decisions waiting on a person   open issues carrying the review label;
#   - repository setup to fix         open issues parked `<!-- agent-retry-pending: <route> configuration -->`;
#   - pull requests handed to a person open pull requests carrying the review label, or a
#                                     `<!-- gate-stranded -->` notice from the gate sweep;
#   - retries in progress             open issues whose newest comment is any other retry park
#                                     (`credits`, `outage`, `environment`, `runner-lost`, `slow`, ...);
#   - stale reports                   open issues carrying the stale-report label (FR-020);
# and the autonomy figure over the last 14 days (FR-023): the share of finished issues that went
# from opened to closed with no person acting after their first hour, and the gate's verdict split.
#
# No new clock ("No new clock", spec 009): the belt runs this on every pass and it rewrites the
# issue only when the digest it wrote is a day old by the timestamp it carries, so a late, missed
# or doubled belt run changes nothing. Entries that were not in the last rewrite are named once,
# in one comment mentioning DIGEST_NOTIFY.
#
# It reads only. Every write goes through `forge_write`, which `--dry-run` (or DIGEST_DRY_RUN=true)
# turns into a log line. Reads are GraphQL pages of 100 (50 for the finished issues, which carry
# their timelines) and REST pages of 100, at most DIGEST_MAX_PAGES of each: about a dozen calls a
# day, and one paged query on a pass that finds the digest current.
#
# Reads: REPO, GH_TOKEN, BOT_LOGIN, REVIEW_LABEL, HOLD_LABEL, STALE_AUDIT_LABEL, DIGEST_TITLE,
#        DIGEST_NOTIFY (logins, comma- or space-separated), DIGEST_MAX_PAGES, DIGEST_DRY_RUN,
#        NOW (epoch seconds, tests).
set -euo pipefail

# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"

: "${REPO:?loop-digest: REPO is required}"
dry_run="${DIGEST_DRY_RUN:-false}"
[ "${1:-}" != "--dry-run" ] || dry_run=true
now="${NOW:-$(date -u +%s)}"
owner="${REPO%%/*}"
name="${REPO#*/}"
review="${REVIEW_LABEL:-review}"
hold="${HOLD_LABEL:-hold}"
stale="${STALE_AUDIT_LABEL:-stale-audit}"
title="${DIGEST_TITLE:-Loop digest}"
export DIGEST_BOT="${BOT_LOGIN:-}"
max_pages="${DIGEST_MAX_PAGES:-5}"
case "$max_pages" in '' | *[!0-9]* | 0) max_pages=5 ;; esac
# A day, by the timestamp the digest carries; 14 days for the autonomy figure (FR-023).
every_seconds=86400
window_days=14
window_start=$((now - window_days * 86400))
window_iso="$(date -u -d "@$window_start" +%Y-%m-%dT%H:%M:%SZ)"
now_iso="$(date -u -d "@$now" +%Y-%m-%dT%H:%M:%SZ)"

record() {
  OUTCOME="$1" ROUTE=loop-digest SUBJECT="$2" REASON="$3" DETAIL="$4" \
    bash "$(dirname "${BASH_SOURCE[0]}")/../../outcome/record-outcome/record-outcome.sh" ||
    echo "::warning::loop-digest: could not record the outcome ($3)."
}

# The one writer. Its first argument says what the write is for; the rest is the gh call.
forge_write() {
  local what="$1"
  shift
  if [ "$dry_run" = "true" ]; then
    echo "dry-run: would $what (gh $1 $2)." >&2
    return 0
  fi
  gh "$@"
}

# Who wrote a thing: the App or the workflow token, whichever spelling the API uses (GraphQL
# drops the `[bot]` suffix REST keeps). Composed into every filter below.
# shellcheck disable=SC2016 # jq variables, not shell ones
DIGEST_JQ='
def norm: (. // "") | sub("\\[bot\\]$"; "");
def by_loop: (.author.login // .user.login // "" | norm) as $who | $who != "" and ($who == ($ENV.DIGEST_BOT | norm) or $who == "github-actions");
def bare_marker($kind): (. // "") | gsub("\r"; "") | split("\n") | any(test("^ {0,3}<!-- " + $kind + " -->[ \\t]*$"));
def day: .[0:10] | split("-") | reverse | join("/");
def safe: (. // "") | gsub("@"; "@​") | gsub("<"; "&lt;") | gsub("[\r\n]+"; " ");
'

# Every node of a paged GraphQL connection, one compact JSON object per line. $1 is the query,
# $2 the jq path of the connection; the rest are variables. Stops after DIGEST_MAX_PAGES pages.
graphql_nodes() {
  local query="$1" path="$2" after="" page=0 data
  shift 2
  while [ "$page" -lt "$max_pages" ]; do
    page=$((page + 1))
    if [ -n "$after" ]; then
      data="$(gh api graphql -f query="$query" "$@" -f after="$after")" || return 1
    else
      data="$(gh api graphql -f query="$query" "$@")" || return 1
    fi
    jq -c "${path}.nodes[]? | select(. != null and . != {})" <<<"$data"
    [ "$(jq -r "${path}.pageInfo.hasNextPage // false" <<<"$data")" = "true" ] || return 0
    after="$(jq -r "${path}.pageInfo.endCursor // empty" <<<"$data")"
    [ -n "$after" ] || return 0
  done
  echo "::warning::loop-digest: read the first ${max_pages} pages only; the digest may be incomplete." >&2
}

# shellcheck disable=SC2016 # GraphQL variables
OPEN_ISSUES='query DigestOpenIssues($owner: String!, $name: String!, $after: String) {
  repository(owner: $owner, name: $name) {
    issues(states: OPEN, first: 100, after: $after, orderBy: {field: CREATED_AT, direction: ASC}) {
      pageInfo { hasNextPage endCursor }
      nodes { number title createdAt body author { login } labels(first: 30) { nodes { name } }
        comments(last: 1) { nodes { createdAt body author { login } } } }
    }
  }
}'
# shellcheck disable=SC2016
OPEN_PULL_REQUESTS='query DigestOpenPullRequests($owner: String!, $name: String!, $after: String) {
  repository(owner: $owner, name: $name) {
    pullRequests(states: OPEN, first: 50, after: $after, orderBy: {field: CREATED_AT, direction: ASC}) {
      pageInfo { hasNextPage endCursor }
      nodes { number title createdAt labels(first: 30) { nodes { name } }
        comments(last: 30) { nodes { createdAt body author { login } } } }
    }
  }
}'
# shellcheck disable=SC2016
FINISHED_ISSUES='query DigestFinishedIssues($q: String!, $after: String) {
  search(query: $q, type: ISSUE, first: 50, after: $after) {
    pageInfo { hasNextPage endCursor }
    nodes { ... on Issue { number createdAt closedAt stateReason
      timelineItems(first: 100, itemTypes: [ISSUE_COMMENT, LABELED_EVENT, UNLABELED_EVENT, ASSIGNED_EVENT, UNASSIGNED_EVENT, CLOSED_EVENT, REOPENED_EVENT, RENAMED_TITLE_EVENT]) {
        nodes { __typename
          ... on IssueComment { createdAt author { __typename login } }
          ... on LabeledEvent { createdAt actor { __typename login } }
          ... on UnlabeledEvent { createdAt actor { __typename login } }
          ... on AssignedEvent { createdAt actor { __typename login } }
          ... on UnassignedEvent { createdAt actor { __typename login } }
          ... on ClosedEvent { createdAt actor { __typename login } }
          ... on ReopenedEvent { createdAt actor { __typename login } }
          ... on RenamedTitleEvent { createdAt actor { __typename login } } } } } }
  }
}'

# 1. The open issues, which also hold the digest itself.
if ! issues="$(graphql_nodes "$OPEN_ISSUES" '.data.repository.issues' -f owner="$owner" -f name="$name" | jq -s '.')"; then
  echo "::warning::loop-digest: the open issues could not be read; the next sweep will try again."
  exit 0
fi

current="$(jq -r "${MARKERS_JQ} ${DIGEST_JQ}"'
  [.[] | select(by_loop and (.body | bare_marker("loop-digest")))] | sort_by(.number) | .[0] // empty
  | [.number, ([.body | marker_values("loop-digest-written")] | last // ""), ([.body | marker_values("loop-digest-entries")] | last // "")]
  | @tsv' <<<"$issues")"
digest_number=""
written=""
previous_entries=""
[ -z "$current" ] || IFS=$'\t' read -r digest_number written previous_entries <<<"$current"

# 2. The day rule, by timestamp.
if [ -n "$digest_number" ] && [ -n "$written" ]; then
  if written_at="$(date -u -d "$written" +%s 2>/dev/null)" && [ $((now - written_at)) -lt "$every_seconds" ] && [ "$written_at" -le "$now" ]; then
    hours=$(((now - written_at) / 3600))
    echo "The digest #${digest_number} was written ${hours}h ago; it is rewritten once it is a day old."
    record no-action "#${digest_number}" digest-current "The digest is ${hours} hours old; nothing to rewrite."
    exit 0
  fi
fi

# 3. What the rewrite needs. A read that fails leaves its part out and says so, never the rest.
prs="[]"
if ! prs="$(graphql_nodes "$OPEN_PULL_REQUESTS" '.data.repository.pullRequests' -f owner="$owner" -f name="$name" | jq -s '.')"; then
  echo "::warning::loop-digest: the open pull requests could not be read; that section is left out."
  prs="null"
fi
finished="[]"
if ! finished="$(graphql_nodes "$FINISHED_ISSUES" '.data.search' -f q="repo:${REPO} is:issue is:closed closed:>=${window_iso:0:10}" | jq -s '.')"; then
  echo "::warning::loop-digest: the finished issues could not be read; the autonomy figure is left out."
  finished="null"
fi
verdicts_file="$(mktemp)"
trap 'rm -f "$verdicts_file"' EXIT
verdicts_ok=true
page=0
while [ "$page" -lt "$max_pages" ]; do
  page=$((page + 1))
  if ! chunk="$(gh api "repos/$REPO/issues/comments?since=${window_iso}&per_page=100&page=${page}")"; then
    echo "::warning::loop-digest: the gate's verdicts could not be read; the split is left out."
    verdicts_ok=false
    break
  fi
  jq -c --arg from "$window_iso" "${MARKERS_JQ}${DIGEST_JQ}"'
    .[]? | select(by_loop and .created_at >= $from and ((.body // "") | marker_present("agent-merge-gate")))
    | (.body | capture("\\*\\*Verdict:\\*\\* *(?<w>[a-z]+)")? | .w) // empty' <<<"$chunk" >>"$verdicts_file"
  [ "$(jq 'length' <<<"$chunk")" -ge 100 ] || break
done
verdicts="null"
[ "$verdicts_ok" != "true" ] || verdicts="$(jq -s '.' "$verdicts_file")"

# 4. The entries, each with a key that names its section and number, so the next rewrite can
# tell which ones are new.
entries="$(jq -n --argjson issues "$issues" --argjson prs "$prs" \
  --arg review "$review" --arg hold "$hold" --arg stale "$stale" "${MARKERS_JQ} ${DIGEST_JQ}"'
  def labelled($l): [.labels.nodes[]?.name] | index($l) != null;
  def park: (.comments.nodes[-1]? // null) as $c
    | if $c != null and ($c | by_loop) then ([$c.body | marker_values("agent-retry-pending")] | last // null) as $v
        | if $v == null then null else ($v | split(" ")) as $p | {route: $p[0], kind: ($p[1] // "unknown"), at: $c.createdAt} end
      else null end;
  def kind_words: {
      credits: "the day'"'"'s AI credits ran out",
      outage: "a provider outage",
      environment: "the sandbox'"'"'s network stopped it",
      "runner-lost": "its runner was lost",
      slow: "slow lane: its retry budget is spent, one try every few days"
    }[.] // .;
  [$issues[] | select(((.body | bare_marker("loop-digest")) and by_loop) | not)] as $open
  | [$open[] | select(labelled($review))
      | {key: "d\(.number)", section: "decisions", number, title,
         note: "labelled `\($review)`, opened \(.createdAt | day)"}]
  + [$open[] | select((labelled($review) or labelled($hold)) | not) | park as $p | select($p != null and $p.kind == "configuration")
      | {key: "s\(.number)", section: "setup", number, title,
         note: "\($p.route) stopped in a setup step before the agent ran; parked \($p.at | day) and retried by the belt"}]
  + (if $prs == null then [] else
      [$prs[] | ([.comments.nodes[]? | select(by_loop and (.body | bare_marker("gate-stranded")))] | last // null) as $s
        | select(labelled($review) or $s != null)
        | {key: "p\(.number)", section: "pulls", number, title,
           note: (if $s != null then "the gate stopped offering it (stranded \($s.createdAt | day))" else "labelled `\($review)`" end)}]
    end)
  + [$open[] | select((labelled($review) or labelled($hold)) | not) | park as $p | select($p != null and $p.kind != "configuration")
      | {key: "r\(.number)", section: "retries", number, title,
         note: "\($p.route): \($p.kind | kind_words), waiting since \($p.at | day)"}]
  + [$open[] | select(labelled($stale) and (labelled($review) | not))
      | {key: "a\(.number)", section: "stale", number, title,
         note: "labelled `\($stale)`: nobody actioned the report"}]')"

autonomy="$(jq -rn --argjson finished "$finished" --argjson verdicts "$verdicts" --arg from "$window_iso" --argjson days "$window_days" '
  (if $finished == null then "- Finished issues: could not be read this time."
   else [$finished[] | select(.number != null and (.closedAt // "") >= $from and .stateReason != "NOT_PLANNED" and .stateReason != "DUPLICATE")
          | (.createdAt | fromdate) as $c
          | [.timelineItems.nodes[]? | (.actor // .author) as $who
              | select($who != null and $who.__typename != "Bot" and ((.createdAt | fromdate) > $c + 3600))] | length == 0] as $f
     | ($f | length) as $n | ([$f[] | select(.)] | length) as $u
     | if $n == 0 then "- No issue was finished in the last \($days) days."
       else "- \($u) of \($n) finished issues (\(($u * 100 / $n) | floor)%) went from opened to closed with no person acting after their first hour."
       end
   end),
  (if $verdicts == null then "- Gate verdicts: could not be read this time."
   elif ($verdicts | length) == 0 then "- Gate verdicts: none in the last \($days) days."
   else "- Gate verdicts: " + ([$verdicts | group_by(.)[] | "\(.[0]) \(length)"] | join(", ")) + " (\($verdicts | length) in all)."
   end)')"

keys="$(jq -r '[.[].key] | join(" ") | if . == "" then "none" else . end' <<<"$entries")"
read -r -a before <<<"${previous_entries:-}"
new_entries="$(jq --arg before " ${before[*]:-} " '[.[] | .key as $k | select(($before | contains(" \($k) ")) | not)]' <<<"$entries")"

# 5. The body.
section() {
  jq -r --arg s "$1" --arg heading "$2" "${DIGEST_JQ}"'
    [.[] | select(.section == $s)] as $e
    | "\n## \($heading) (\($e | length))\n",
      (if ($e | length) == 0 then "Nothing.\n" else
        ($e[:50][] | "- #\(.number) \(.title | safe): \(.note)"),
        (if ($e | length) > 50 then "- and \(($e | length) - 50) more" else empty end)
      end)' <<<"$entries"
}
body="$(
  marker_line loop-digest-written "$now_iso"
  marker_line loop-digest-entries "$keys"
  printf '<!-- loop-digest -->\n'
  printf 'Everything the loop is waiting on a person for, rewritten in place at most once a day by the belt. Last rewritten %s UTC.\n\n' "$(date -u -d "@$now" '+%d/%m/%Y %H:%M')"
  section decisions "Decisions waiting on a person"
  section setup "Repository setup to fix"
  section pulls "Pull requests handed to a person"
  section retries "Retries in progress"
  section stale "Stale reports"
  printf '\n## Autonomy, last %s days\n\n%s\n' "$window_days" "$autonomy"
)"

# 6. The writes.
if [ -z "$digest_number" ]; then
  url="$(forge_write "open the digest issue" issue create --repo "$REPO" --title "$title" --body "$body")" || {
    echo "::warning::loop-digest: could not open the digest issue; the next sweep will try again."
    exit 0
  }
  digest_number="$(printf '%s' "$url" | sed -n 's#.*/issues/\([0-9]*\)$#\1#p')"
else
  forge_write "rewrite digest #${digest_number}" issue edit "$digest_number" --repo "$REPO" --title "$title" --body "$body" >/dev/null || {
    echo "::warning::loop-digest: could not rewrite #${digest_number}; the next sweep will try again."
    exit 0
  }
fi

mentions=""
for login in $(printf '%s' "${DIGEST_NOTIFY:-}" | tr ',' ' '); do
  login="${login#@}"
  if [[ "$login" =~ ^[A-Za-z0-9][A-Za-z0-9-]*(/[A-Za-z0-9._-]+)?$ ]]; then
    mentions="${mentions:+$mentions }@${login}"
  else
    echo "::warning::loop-digest: '${login}' is not a login; not mentioned."
  fi
done
count="$(jq 'length' <<<"$new_entries")"
if [ -n "$mentions" ] && [ "$count" -gt 0 ]; then
  comment="$(
    printf '%s: new in the digest since its last rewrite:\n\n' "$mentions"
    jq -r "${DIGEST_JQ}"'
      {decisions: "Decision waiting on a person", setup: "Repository setup to fix", pulls: "Pull request handed to a person",
       retries: "Retry in progress", stale: "Stale report"} as $name
      | .[] | "- \($name[.section]): #\(.number) \(.title | safe): \(.note)"' <<<"$new_entries"
  )"
  forge_write "mention ${mentions} on digest #${digest_number:-new} with ${count} new entries" \
    issue comment "${digest_number:-0}" --repo "$REPO" --body "$comment" >/dev/null ||
    echo "::warning::loop-digest: could not post the notice of new entries."
fi

total="$(jq 'length' <<<"$entries")"
echo "Digest: ${total} entries, ${count} new$([ "$dry_run" = "true" ] && echo ' (dry run: nothing written)')."
record acted "#${digest_number:-new}" digest-written "Rewrote the digest: ${total} entries, ${count} new."
