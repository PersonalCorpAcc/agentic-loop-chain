#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/outcome/record-outcome/list-silent-jobs.sh. Profile digest: 785a8c606d65. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Every deterministic router job that writes no outcome line, one per line (FR-058, FR-173).
#
# The jobs are read from the router itself. The route matrix used to walk a fixed list, which
# omitted five jobs added after it was written, and one of them -- nudge-belt, which runs on
# almost every router run -- wrote nothing, so a day's outcome lines undercounted its runs and
# nothing noticed (audit 30/11/2026). A caller job (call-*) has no steps of its own; its worker
# records instead. A step that runs a managed script says what it did there (FR-086), so the
# script is read as part of the job.
#
# Usage: list-silent-jobs.sh [router file] [actions directory]
# Defaults are this file's neighbours, which is the layout in both the package and a consumer.
# Exits 2 when the router cannot be read or names no job, so "could not read" is never "nothing
# silent".
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROUTER="${1:-${HERE%/actions/*}/workflows/work-router.yml}"
ACTIONS="${2:-${HERE%/actions/*}/actions}"

[ -f "$ROUTER" ] || { echo "list-silent-jobs: no router at ${ROUTER}" >&2; exit 2; }
router="$(tr -d '\r' <"$ROUTER")"

mapfile -t jobs < <(awk '
  /^jobs:$/ { in_jobs = 1; next }
  in_jobs && /^[^ #]/ { in_jobs = 0 }
  in_jobs && /^  [a-z][a-z0-9-]*:$/ { sub(/^  /, ""); sub(/:$/, ""); print }
' <<<"$router" | grep -v '^call-' || true)
[ "${#jobs[@]}" -gt 0 ] || { echo "list-silent-jobs: ${ROUTER} names no job" >&2; exit 2; }

for job in "${jobs[@]}"; do
  # The job's block: its key to the next job's key, or to the end of the file for the last.
  block="$(awk -v key="  ${job}:" '
    $0 == key { found = 1; print; next }
    found && /^  [a-z][a-z0-9-]*:$/ { exit }
    found { print }
  ' <<<"$router")"
  while IFS= read -r called; do
    [ -f "${ACTIONS}/${called}" ] && block="${block}"$'\n'"$(tr -d '\r' <"${ACTIONS}/${called}")"
  done < <(grep -oE 'bash \./\.github/actions/[A-Za-z0-9_./-]+\.sh' <<<"$block" | sed 's|^bash \./\.github/actions/||' || true)
  if ! grep -q 'record-outcome' <<<"$block" && ! grep -q 'outcome=' <<<"$block"; then
    echo "$job"
  fi
done
