#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/approve-runs/approve-runs.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Approving workflow runs that wait for approval, written once (deep review P-09). Sourced, never
# run. The router's bot-approve job and the belt's pull-request sweep each carried the same lines,
# word for word, and both had to learn the same two lessons separately.
#
# Reads: REPO, GH_TOKEN.

# Every run waiting for approval, one per line: id, branch, event and workflow name, tab-separated.
#
# GitHub's runs list stopped returning runs that wait for approval to any filtered query --
# status=action_required, branch=, event=, head_sha= all answer nothing for them -- while the
# unfiltered list still shows them (chain #299, 30/11/2026: the belt never approved its CI). So the
# recent runs are read unfiltered and selected here. Returns gh's status.
waiting_runs() {
  gh api "repos/$REPO/actions/runs?per_page=100" \
    --jq '.workflow_runs[] | select(.conclusion == "action_required") | [.id, .head_branch, .event, .name] | @tsv'
}

# Approve one run. Only a run id: on a 5xx gh can print the error body where the answer goes, and
# approving "{" is a 404 that ended the job (chain canary, 21/11/2026). Returns non-zero, saying
# so, for a value that is not an id or a refused approval; the caller decides what that ends.
approve_run() {
  local run_id="${1%$'\r'}"
  case "$run_id" in '' | *[!0-9]*) echo "::warning::Skipping '$run_id': not a run id"; return 1 ;; esac
  echo "Approving run $run_id"
  gh api "repos/$REPO/actions/runs/$run_id/approve" --method POST >/dev/null
}
