#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/measure-change-reach/measure-change-reach.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# How far a pull request reaches, measured before any model reads it (feature 009 FR-001 to
# FR-004). The merge gate's most consequential input is computed here from facts a shell can
# check: which paths the change touches and how big it is.
#
#   high    an owner path, or a size at or over a high threshold: a person decides
#   medium  a sensitive path, an owner-path migration that only adds schema, or a size at or over
#           a medium threshold:
#           the agent is told, and any doubt is a person's
#   low     none of those
#
# Reads the comparison `list-protected-changes.sh` already fetched, so it costs no API call and
# sees the same files the protected-file rule saw. Protected files are that script's rule, not
# this one's.
#
# Fails closed, like the protected-file rule (FR-156): a comparison it cannot read, a pattern
# grep cannot compile or a threshold that is not a whole number is a `high` reach with the
# reason as its signal. The step never goes red, because an unset level would read as "nothing
# to see".
#
# Environment:
#   COMPARE_FILE       the comparison (the compare endpoint's object, or a list of files)
#   OWNER_PATHS        extended regular expression; a match is high and names its owners
#   SENSITIVE_PATHS    extended regular expression; a match is at least medium
#   IGNORE_PATHS       extended regular expression; matching files count toward no size and no
#                      path class (tests, generated code: the stack packs' and the profile's)
#   HIGH_FILES HIGH_LINES MEDIUM_FILES MEDIUM_LINES   whole numbers; 0 turns a threshold off
#   MIGRATION_FILES MIGRATION_EXCLUDE                 the packs' migration patterns (may be empty)
#   CODEOWNERS_FILE    the repository's CODEOWNERS, when it has one
# Outputs: level, high (true|false), owner_hit (true|false), owners (space separated),
#          signals (one per line), files_counted, lines_counted.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="${GITHUB_OUTPUT:-/dev/stdout}"

level=low
signals=""
owner_hit=false
owners=""
files_counted=0
lines_counted=0

signal() { signals="${signals}${signals:+$'\n'}$1"; }
raise() {
  case "$1:$level" in
    high:*) level=high ;;
    medium:low) level=medium ;;
  esac
}
# The paths a pattern matches, or nothing for an empty pattern: an empty expression matches every
# line in grep, which would put every pull request in every class.
matching() {
  local pattern="$1" paths="$2"
  [ -n "$pattern" ] || return 0
  printf '%s\n' "$paths" | grep -E -- "$pattern" || true
}
joined() { printf '%s\n' "$1" | grep -v '^$' | tr '\n' ' ' | sed 's/ $//'; }

problem=""
for name in OWNER_PATHS SENSITIVE_PATHS IGNORE_PATHS MIGRATION_FILES MIGRATION_EXCLUDE; do
  pattern="${!name:-}"
  [ -n "$pattern" ] || continue
  # grep answers 2 for an expression it cannot compile, distinct from 1 for no match.
  status=0
  printf '' | grep -E -- "$pattern" >/dev/null 2>&1 || status=$?
  if [ "$status" -gt 1 ]; then problem="${name} is not a valid extended regular expression"; break; fi
done
if [ -z "$problem" ]; then
  for name in HIGH_FILES HIGH_LINES MEDIUM_FILES MEDIUM_LINES; do
    case "${!name:-}" in ""|*[!0-9]*) problem="${name} is not a whole number: '${!name:-}'"; break ;; esac
  done
fi

files_json=""
if [ -z "$problem" ]; then
  if [ ! -s "${COMPARE_FILE:-}" ]; then
    problem="the pull request's changes could not be read"
  elif ! files_json="$(jq -c 'if type == "array" then . else (.files // []) end
      | map({filename, status, previous_filename, changes: ((.additions // 0) + (.deletions // 0)), patch: (.patch // "")})' "$COMPARE_FILE")"; then
    problem="the pull request's changes were not in a shape this check can read"
  fi
fi

if [ -n "$problem" ]; then
  raise high
  signal "reach could not be measured (${problem}), so a person must look"
else
  all_paths="$(jq -r '.[] | .filename, (.previous_filename // empty)' <<<"$files_json")"
  # Matched by grep, the one regular-expression dialect every pattern here is written for, and
  # removed by name.
  ignored="$(matching "${IGNORE_PATHS:-}" "$(jq -r '.[].filename' <<<"$files_json")")"
  counted_json="$(jq -c --arg ignored "$ignored" '($ignored | split("\n")) as $skip | [.[] | select(.filename as $f | $skip | index($f) | not)]' <<<"$files_json")"
  counted_paths="$(jq -r '.[] | .filename, (.previous_filename // empty)' <<<"$counted_json")"
  files_counted="$(jq -r 'length' <<<"$counted_json")"
  lines_counted="$(jq -r '[.[].changes] | add // 0' <<<"$counted_json")"

  # A newly added migration that the pack can show only adds schema is a second look, not its
  # owner's: it loses nothing. An edited migration never qualifies, because changing one that
  # may already have run is exactly what its owner must see.
  additive=""
  if [ -n "${MIGRATION_FILES:-}" ]; then
    while IFS= read -r candidate; do
      [ -n "$candidate" ] || continue
      if [ -n "${MIGRATION_EXCLUDE:-}" ] && printf '%s\n' "$candidate" | grep -qE -- "$MIGRATION_EXCLUDE"; then continue; fi
      if jq -r --arg f "$candidate" '.[] | select(.filename == $f) | .patch' <<<"$counted_json" |
        bash "$here/migration-is-additive.sh" >/dev/null; then
        additive="${additive}${additive:+$'\n'}${candidate}"
      fi
    done < <(jq -r '.[] | select(.status == "added") | .filename' <<<"$counted_json" | grep -E -- "$MIGRATION_FILES" || true)
  fi

  # An additive migration only ever lowers an owner hit: it is never a signal of its own.
  owner_paths="$(matching "${OWNER_PATHS:-}" "$counted_paths")"
  if [ -n "$additive" ]; then
    additive="$(printf '%s\n' "$additive" | grep -Fxf <(printf '%s\n' "$owner_paths") || true)"
    [ -z "$additive" ] || owner_paths="$(printf '%s\n' "$owner_paths" | grep -vFxf <(printf '%s\n' "$additive") || true)"
  fi
  if [ -n "$owner_paths" ]; then
    raise high
    owner_hit=true
    signal "owner paths changed: $(joined "$owner_paths")"
  fi
  [ "${HIGH_FILES}" -gt 0 ] && [ "$files_counted" -ge "$HIGH_FILES" ] &&
    { raise high; signal "${files_counted} files changed, at or over the high threshold of ${HIGH_FILES}"; }
  [ "${HIGH_LINES}" -gt 0 ] && [ "$lines_counted" -ge "$HIGH_LINES" ] &&
    { raise high; signal "${lines_counted} lines changed, at or over the high threshold of ${HIGH_LINES}"; }

  if [ -n "$additive" ]; then
    raise medium
    signal "migrations that only add schema: $(joined "$additive")"
  fi
  sensitive="$(matching "${SENSITIVE_PATHS:-}" "$counted_paths")"
  [ -n "$sensitive" ] && { raise medium; signal "sensitive paths changed: $(joined "$sensitive")"; }
  [ "${MEDIUM_FILES}" -gt 0 ] && [ "$files_counted" -ge "$MEDIUM_FILES" ] &&
    { raise medium; signal "${files_counted} files changed, at or over the medium threshold of ${MEDIUM_FILES}"; }
  [ "${MEDIUM_LINES}" -gt 0 ] && [ "$lines_counted" -ge "$MEDIUM_LINES" ] &&
    { raise medium; signal "${lines_counted} lines changed, at or over the medium threshold of ${MEDIUM_LINES}"; }

  [ -n "$signals" ] || signal "no reach signal: ${files_counted} files and ${lines_counted} lines counted, no owner or sensitive path"
  if [ -n "$ignored" ]; then
    signal "not counted: $(printf '%s\n' "$ignored" | grep -c .) files matching the ignored paths"
  fi

  # Who to ask. CODEOWNERS refines the request; it never decides whether there is one.
  if [ -n "${CODEOWNERS_FILE:-}" ] && [ -f "$CODEOWNERS_FILE" ]; then
    owners="$(printf '%s\n' "$all_paths" | bash "$here/owners.sh" "$CODEOWNERS_FILE")"
  fi
fi

# A per-run delimiter: every multi-line value is built from paths the pull request chose, and a
# path equal to a fixed delimiter would close the block early and let the lines after it set
# outputs, `level` among them.
delimiter="REACH_$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
{
  echo "level=$level"
  echo "high=$([ "$level" = high ] && echo true || echo false)"
  echo "owner_hit=$owner_hit"
  echo "owners=$owners"
  echo "files_counted=$files_counted"
  echo "lines_counted=$lines_counted"
  printf 'signals<<%s\n%s\n%s\n' "$delimiter" "$signals" "$delimiter"
} >>"$out"
echo "Change reach: ${level}."
printf '%s\n' "$signals"
