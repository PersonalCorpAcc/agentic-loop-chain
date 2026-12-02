#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/outcome/validate-merge-gate-output/validate-merge-gate-output.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
# Print the deterministic merge-gate outcome: merge, approve, review, remediated, changes, or
# invalid.
#
# `merge` and `approve` are the same judgement about the change and different answers to
# what happens next, which is the repository's policy rather than the agent's (FR-035).
# Both are accepted here whatever the policy says, because the workflow decides what to do
# with them: a gate that called the agent invalid for saying `merge` where nothing
# auto-merges would throw away a perfectly good assessment over a word.

set -euo pipefail

output_file="$1"
# The number the comment had to be on. An issue for an ordinary pull request; the pull
# request itself for a promotion, which carries a set of issues and belongs to none of them
# (FR-056). Nothing here cares which: a comment is matched by the number it targets.
issue_number="$2"
ci_conclusion="$3"
# Whether the gate found the pull request in conflict with its base. On green CI that is the
# one case where the agent is told to push: step 4b merges the base in, verifies and says
# `remediated`. Without this the validator refused that verdict and the fix was discarded on
# the default `merge-target` path (review WF-04). Absent means no conflict. Any conclusion but
# `failure` counts: a conflicting pull request usually has no CI result at all (FR-108).
has_conflicts="${4:-false}"
# The pull request under assessment. An agent that addresses its verdict to the pull request
# rather than the issue has still answered for the same subject, and throwing a valid `merge`
# away over the number cost a served repository one of its six attempts (21/11/2026, PR #266, issue
# #264). The conclude job posts the comment where it belongs whatever number it carried.
pr_number="${5:-$issue_number}"
# `fix` or `review` (feature 007 X08, FR-024). Under review the gate never pushes: `changes` is
# its request for changes, valid with no push, and `remediated` is not available. Under fix,
# today's gate, `changes` is not a verdict at all.
gate_mode="${6:-fix}"

if [ ! -f "$output_file" ] || ! jq -e '.items | arrays' "$output_file" >/dev/null 2>&1; then
  echo invalid
  exit 0
fi

# The agent emits exactly one comment on the source issue. Its verdict tells the
# workflow which App-token state transition to perform.
jq -r --arg issue "$issue_number" --arg pr "$pr_number" --arg conclusion "$ci_conclusion" --arg conflicts "$has_conflicts" --arg mode "$gate_mode" '
  .items as $items
  | ($items
    | [.[] | select(.type == "add_comment" and ((.item_number | tostring) as $n | $n == $issue or $n == $pr) and (.body | type == "string"))]
    | map(.body |
        if test("\\*\\*Verdict:\\*\\*\\s*(merge|approve|review|remediated|changes)($|[^a-zA-Z_-])"; "i") then
          capture("\\*\\*Verdict:\\*\\*\\s*(?<v>merge|approve|review|remediated|changes)($|[^a-zA-Z_-])"; "i").v | ascii_downcase
        else empty end
      )
    | .[0] // "invalid") as $outcome
  | ([$items[] | select(.type == "push_to_pull_request_branch")] | length) as $pushes
  | if $mode == "review" and $pushes > 0 then "invalid"
    elif $mode == "review" and $outcome == "remediated" then "invalid"
    elif $outcome == "changes" then (if $mode == "review" and $pushes == 0 then "changes" else "invalid" end)
    elif $outcome == "merge" and $conclusion == "success" and $pushes == 0 then "merge"
    elif $outcome == "approve" and $conclusion == "success" and $pushes == 0 then "approve"
    elif $outcome == "remediated" and $conclusion == "failure" and $pushes == 1 then "remediated"
    elif $outcome == "remediated" and $conclusion != "failure" and $conflicts == "true" and $pushes == 1 then "remediated"
    elif $outcome == "review" and $pushes == 0 then "review"
    else "invalid"
    end
' "$output_file"
