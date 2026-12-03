#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/markers/markers.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The one reader and writer of the loop's HTML comment markers, `<!-- kind: value -->`
# (feature 007 FR-117, FR-157).
#
# A marker counts only where the App writes one: on a line of its own, indented by at most three
# spaces, outside a fenced code block. A marker quoted in prose or inside a fence is a description
# of a marker, not one: a served repository's PR #329 (for #318) said its regression test was "carrying
# `<!-- implement-issue: 207 -->`", and the gate took #207 for the pull request's issue
# (22/11/2026). That rule lived in one reader, resolve-pr-issue.sh, while three others read a
# marker anywhere in a body, so a merged pull request quoting a blocker's marker marked the
# blocker landed (audit 30/11/2026, C3). Every reader now asks this file.
#
# The rule is written once, in jq (`MARKERS_JQ`), so a script can apply it to a body it holds
# (`marker_values`, `marker_has`) and to a list the forge returns (`marker_numbers`) without a
# second spelling that could drift from the first.
#
# Usage: source this file. Every reader takes the body, or the JSON list, on stdin.
#   marker_values KIND          every value of KIND, in order, one per line
#   marker_has KIND VALUE       exit 0 when the body carries KIND with exactly VALUE
#   marker_numbers KIND VALUE   from a JSON array of {number, body}: each number whose body does
#   marker_present KIND         exit 0 when the body carries the valueless `<!-- KIND -->`
#   marker_line KIND VALUE      the marker as the App writes it (the writer)
#   MARKERS_JQ                  the jq definitions, to compose into a filter of your own:
#                               `jq "${MARKERS_JQ} .body | marker_values(\"implement-issue\")"`

# shellcheck shell=bash

# A fence opens on three or more backticks or tildes and closes on a line holding only a run of
# the same character at least as long (CommonMark). The value is everything between `kind: ` and
# ` -->` with no `>` in it, so two markers on one line are not one value.
# shellcheck disable=SC2016 # jq variables, not shell ones
MARKERS_JQ='
def markers_fence_open: (capture("^ {0,3}(?<f>`{3,}|~{3,})")? | .f) // null;
def markers_fence_close($fence):
  ((capture("^ {0,3}(?<f>`{3,}|~{3,})[ \\t]*$")? | .f) // null) as $f
  | $f != null and ($f[0:1] == $fence[0:1]) and (($f | length) >= ($fence | length));
def markers_lines:
  (if type == "string" then . else "" end | gsub("\r"; "") | split("\n")) as $lines
  | (reduce $lines[] as $line ({fence: null, out: []};
      if .fence == null then
        ($line | markers_fence_open) as $open
        | if $open != null then .fence = $open else .out += [$line] end
      elif (.fence as $fence | $line | markers_fence_close($fence)) then .fence = null
      else . end)).out[];
def marker_values($kind):
  markers_lines | (capture("^ {0,3}<!-- " + $kind + ": (?<v>[^\\s>](?:[^>]*[^\\s>])?) -->[ \\t]*$")? | .v) // empty;
def marker_has($kind; $value): any(marker_values($kind); . == $value);
def marker_present($kind): any(markers_lines; test("^ {0,3}<!-- " + $kind + " -->[ \\t]*$"));
'

markers_kind() {
  case "${1:-}" in
    '' | *[!a-z0-9-]*)
      echo "markers: '${1:-}' is not a marker kind (lower-case letters, digits and hyphens)." >&2
      return 2
      ;;
  esac
}

# Every value of a marker kind in the body on stdin, in the order written.
marker_values() {
  markers_kind "${1:-}" || return 2
  jq -Rsr --arg kind "$1" "${MARKERS_JQ} marker_values(\$kind)"
}

# Whether the body on stdin carries the marker with exactly this value.
marker_has() {
  markers_kind "${1:-}" || return 2
  jq -Rse --arg kind "$1" --arg value "${2:-}" "${MARKERS_JQ} marker_has(\$kind; \$value)" >/dev/null
}

# From a JSON array of objects with `number` and `body` on stdin, the number of each one whose
# body carries the marker with exactly this value, in the order given.
marker_numbers() {
  markers_kind "${1:-}" || return 2
  jq -r --arg kind "$1" --arg value "${2:-}" \
    "${MARKERS_JQ} .[]? | select((.body // \"\") | marker_has(\$kind; \$value)) | .number"
}

# Whether the body on stdin carries the valueless marker `<!-- KIND -->`, by the same rule.
marker_present() {
  markers_kind "${1:-}" || return 2
  jq -Rse --arg kind "$1" "${MARKERS_JQ} marker_present(\$kind)" >/dev/null
}

# The marker as the App writes it: one line, nothing else on it.
marker_line() {
  markers_kind "${1:-}" || return 2
  printf '<!-- %s: %s -->\n' "$1" "${2:?marker_line: a value is required}"
}
