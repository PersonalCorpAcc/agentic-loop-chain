#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/router-dispatch/router-dispatch.sh. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Start one of the router's routes, the one way the loop does it (deep review P-07). Sourced, never
# run. Sixteen call sites each wrote the dispatch out and restated why, and they had drifted in
# what they sent and in whether a refusal ended the script.
#
# A dispatch runs the router file at the ref it names (FR-025), so the ref is always the default
# branch, whose router is the installed one: a stage branch's router may be older or newer.
#
#   dispatch_route <operation> [<input>=<value> ...]
#
# Reads REPO and DEFAULT_BRANCH (DISPATCH_REF overrides it for a caller that was handed the ref).
# Returns gh's status, and prints nothing, so a caller decides what a refusal means: one refused
# dispatch must not end a sweep (FR-131).
dispatch_route() {
  local operation="$1" pair
  shift
  local ref="${DISPATCH_REF:-${DEFAULT_BRANCH:-}}"
  if [ -z "$ref" ]; then
    echo "::error::dispatch_route ${operation}: no ref; set DEFAULT_BRANCH" >&2
    return 2
  fi
  local args=(-f "ref=${ref}" -f "inputs[operation]=${operation}")
  for pair in "$@"; do
    args+=(-f "inputs[${pair%%=*}]=${pair#*=}")
  done
  gh api "repos/${REPO}/actions/workflows/work-router.yml/dispatches" --method POST "${args[@]}" >/dev/null
}
