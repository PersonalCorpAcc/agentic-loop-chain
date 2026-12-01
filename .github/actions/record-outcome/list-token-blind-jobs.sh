#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/record-outcome/list-token-blind-jobs.sh. Profile digest: 2f3aa67d1219. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Every job that mints an App token and records an outcome whose reason cannot say the token was
# refused, one `<file>:<job>` per line (FR-058, T194).
#
# When the token step failed, the reconcile belt recorded `reason=invalid-input`, which sends the
# reader to look at inputs; the cause was an App not installed on the repository, and every
# scheduled run failed the same way for two days (canary, 16/09/2026). A job that mints a token
# must answer `credential-refused` when that step failed, so its `reason:` names the step:
# `steps.<id>.outcome == 'failure' && 'credential-refused'`. Only a token step that can stop the
# job before its outcome step counts: one under `if: always()` stops nothing, and one after the
# outcome step cannot change it. A job with no outcome step is list-silent-jobs.sh's question.
#
# Usage: list-token-blind-jobs.sh <workflow file>...
# Exits 2 when a file cannot be read, so "could not read" is never "nothing blind".
set -euo pipefail

[ "$#" -gt 0 ] || { echo "list-token-blind-jobs: name at least one workflow file" >&2; exit 2; }

for file in "$@"; do
  [ -f "$file" ] || { echo "list-token-blind-jobs: no workflow at ${file}" >&2; exit 2; }
  name="${file##*/}"
  tr -d '\r' <"$file" | awk -v name="$name" '
    function flush_step() {
      # A token step that runs whatever came before (`if: always()`) gates nothing, and one after
      # the outcome step cannot change what it recorded.
      if (step_token && step_id != "" && !step_always && reasons == "") tokens[++token_count] = step_id
      step_token = 0; step_id = ""; step_always = 0
    }
    function flush_job(   i, needle, found) {
      flush_step()
      if (job != "" && token_count > 0 && reasons != "") {
        for (i = 1; i <= token_count; i++) {
          needle = "steps." tokens[i] ".outcome == \047failure\047 && \047credential-refused\047"
          found = index(reasons, needle) > 0
          if (!found) { print name ":" job; break }
        }
      }
      job = ""; token_count = 0; reasons = ""; delete tokens
    }
    /^jobs:$/ { in_jobs = 1; next }
    in_jobs && /^[^ #]/ { flush_job(); in_jobs = 0; next }
    !in_jobs { next }
    /^  [a-z][a-z0-9_-]*:$/ { flush_job(); job = $1; sub(/:$/, "", job); next }
    job == "" { next }
    /^ +- / { flush_step() }
    /create-github-app-token@/ { step_token = 1 }
    /^ +(- )?if: .*always\(\)/ { step_always = 1 }
    /^ +(- )?id: / { step_id = $0; sub(/^ +(- )?id: */, "", step_id); sub(/ *(#.*)?$/, "", step_id) }
    /^ +reason: / { reasons = reasons "\n" $0 }
    END { flush_job() }
  '
done
