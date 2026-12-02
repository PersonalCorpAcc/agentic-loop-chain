#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/merge-gate/trivial-change.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Did refine mark this issue trivial? Writes `trivial=true|false`.
#
# The gate skips its deep assessment of a trivial change on green CI. Until 30/11/2026 the model
# looked for `<!-- complexity: trivial -->` anywhere in the issue context, so a person quoting the
# marker in a comment, or anywhere in the body, turned the assessment off (audit C3, 007 FR-019,
# FR-157). It counts now only on a line of its own outside a fence in the issue BODY, and only
# when the App made the body's latest edit -- refine writes the marker into the refined body.
# Anything unreadable is not trivial: the cost is a full assessment.
#
# Inputs: REPO, ISSUE, GH_TOKEN, BOT_LOGIN.
set -euo pipefail
out="${GITHUB_OUTPUT:-/dev/stdout}"
# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"

no() { echo "trivial=false" >>"$out"; [ -z "${1:-}" ] || echo "$1"; exit 0; }

case "${ISSUE:-}" in '' | *[!0-9]*) no "No single issue: not a trivial change." ;; esac
[ -n "${BOT_LOGIN:-}" ] || no "No App login installed: not a trivial change."

owner="${REPO%%/*}"; name="${REPO#*/}"
# shellcheck disable=SC2016 # GraphQL variables, not shell
query='query($o:String!,$n:String!,$i:Int!){repository(owner:$o,name:$n){issue(number:$i){body userContentEdits(last:1){nodes{editor{login}}} author{login}}}}'
if ! data="$(gh api graphql -f query="$query" -f o="$owner" -f n="$name" -F i="$ISSUE" 2>/dev/null)"; then
  no "The issue could not be read: not a trivial change."
fi
body="$(jq -r '.data.repository.issue.body // ""' <<<"$data")"
# The latest editor, or the author when the body was never edited.
editor="$(jq -r '.data.repository.issue | (.userContentEdits.nodes[-1].editor.login // .author.login // "")' <<<"$data")"
# GraphQL names an App without the `[bot]` suffix.
if [ "$editor" != "${BOT_LOGIN%\[bot\]}" ] && [ "$editor" != "$BOT_LOGIN" ]; then
  no "The issue body was last written by ${editor:-nobody known}, not the App: not a trivial change."
fi
if marker_has complexity trivial <<<"$body"; then
  echo "trivial=true" >>"$out"
  echo "Refine marked #$ISSUE trivial."
else
  no
fi
