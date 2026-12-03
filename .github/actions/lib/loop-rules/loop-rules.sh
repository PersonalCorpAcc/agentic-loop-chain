#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/loop-rules/loop-rules.sh. Profile digest: 80ad1671f90b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The rules every sweep shares, defined once (feature 007 FR-159, FR-160). Sourced, never run.
# Before 30/11/2026 each sweep carried its own copy and they drifted: the reservation sweep counted
# any `Working (` run although it meant implement's, and the held-for-blockers sweep started
# implement without the authorisation check the orphan restart had (audit C5, H1).
#
# Reads: REPO, BOT_LOGIN, BRANCH_STEM (the projected `branching.branchStem`).

# A jq `select` matching runs titled for <route> on issue <n>, by the router's own run-name shapes:
# `Working (Implement): <title> (#n)` and `Working (Implement): #n`. Route `any` matches every route's
# `Working (` title; `issue` matches any run titled for the issue at all, whatever its prefix.
# A pre-filter (decision D4): a run title is presentation. It only lets a sweep skip work early; the
# worker's own eligibility and the router's concurrency group are the real guarantee.
run_title_filter() {
  local test
  test="$(run_title_test "$@")" || return
  printf 'select(%s)' "$test"
}

# The bare test run_title_filter selects on, for a caller that combines it with other tests. A
# pre-filter, like everything that reads a run title (decision D4).
run_title_test() {
  local route="$1" issue="$2" prefix
  case "$route" in
    any) prefix='Working (' ;;
    issue) prefix='' ;;
    implement) prefix='Working (Implement)' ;;
    refine) prefix='Working (Refine)' ;;
    triage) prefix='Working (Triage)' ;;
    *) echo "run_title_test: unknown route $route" >&2; return 2 ;;
  esac
  printf '(.display_title | startswith("%s")) and ((.display_title | endswith("(#%s)")) or (.display_title | endswith(": #%s")))' \
    "$prefix" "$issue" "$issue"
}

# Whether a router run for <issue> is queued or running, by run_title_test <route>. The same
# pre-filter as the test itself (decision D4): the worker's own eligibility and its concurrency
# group make a duplicate harmless; this only avoids starting one. An unreadable answer counts as
# in flight, so nothing is started on a read that failed. retry-pending and restart-orphans each
# kept a copy until 02/12/2026, and the two had drifted: one counted `requested` runs, one did not.
run_in_flight() {
  local route="$1" issue="$2" status live
  for status in queued in_progress waiting pending requested; do
    live=$(gh api "repos/$REPO/actions/workflows/work-router.yml/runs?status=$status&per_page=100" \
      --jq "[.workflow_runs[] | $(run_title_filter "$route" "$issue")] | length" 2>/dev/null || echo 1)
    [ "${live:-1}" -eq 0 ] || return 0
  done
  return 1
}

# The router's authorisation rule (authorize-actor.sh): whoever last added <label> to <issue> is the
# App, the workflow token, or has write access. Anything unreadable is untrusted: the cost is a
# person re-adding the label.
labeller_trusted() {
  local issue="$1" label="$2" actor permission
  actor="$(gh api "repos/$REPO/issues/$issue/events?per_page=100" --paginate \
    --jq ".[] | select(.event == \"labeled\" and .label.name == \"${label}\") | .actor.login" 2>/dev/null | tail -n 1 || true)"
  [ -n "$actor" ] || return 1
  if [ "$actor" = "github-actions[bot]" ] || [ "$actor" = "${BOT_LOGIN:-}" ]; then
    return 0
  fi
  permission="$(gh api "repos/$REPO/collaborators/$actor/permission" --jq '.permission' 2>/dev/null || echo none)"
  case "$permission" in admin | maintain | write) return 0 ;; esac
  echo "#$issue: ${label} was added by $actor ($permission), who may not start an agent here; leaving it."
  return 1
}

# Head branches of this repository's pull requests that are open or merged, one per line. Fails
# (non-zero) when the list cannot be read: unreadable is not "none" (FR-150), so a caller that
# would start implement must skip, not proceed.
loop_change_heads() {
  gh api "repos/$REPO/pulls?state=all&per_page=100" --paginate \
    --jq '.[] | select(.state == "open" or .merged_at != null) | .head.ref'
}

# Does one of <heads> belong to implement work on <issue>? Branch names start with the projected
# stem and the issue number (`agent/{issue}-{run}` gives `agent/` then `<n>-`).
#
# "Is there already a change for this issue?" has two answers on purpose (deep review P-08):
#   - this one, a pre-filter (decision D4) for a sweep over many issues at once: one list read,
#     any open or merged change counts, so the sweep does not start what may be a duplicate;
#   - implement's own eligibility (find-existing-change.sh), the guarantee: the App's recorded
#     linkage for the one issue, where a merged change no longer counts once the issue is held or
#     rolled back, because then a new implement is wanted.
# A sweep that skips here never starts the worker; a worker started any other way still asks the
# guarantee. The router's duplicate check (find-duplicate-implement.sh) asks a third question,
# whether a run is in flight, not whether a change exists.
has_change_for() {
  local issue="$1" heads="$2"
  grep -qE "^${BRANCH_STEM:-agent/}${issue}[-/]" <<<"$heads"
}
