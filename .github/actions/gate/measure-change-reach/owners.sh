#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/measure-change-reach/owners.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Who owns the changed paths, by the repository's CODEOWNERS (feature 009 FR-004). Reads paths on
# stdin, one per line; prints the owners of all of them once each, space separated.
#
# The forge's rule, exactly: a pattern is a gitignore-style glob, and for each path the LAST
# matching line decides its owners, so a later, narrower line overrides an earlier, broader one.
# Collecting every matching line instead asks teams to review changes they no longer own.
#
# Usage: owners.sh <CODEOWNERS file> < paths

set -euo pipefail

file="$1"
[ -f "$file" ] || exit 0

# One glob to an anchored extended regular expression:
#   `**/`  any leading directories      `/**`  everything beneath
#   `*`    within one path segment      `?`    one character within a segment
#   a leading `/` anchors at the root; otherwise the pattern matches at any depth
#   a trailing `/`, or a last segment with no wildcard, also owns everything beneath it;
#   `docs/*` owns the files directly in `docs` and nothing deeper, as the forge documents
glob_to_regex() {
  local pattern="$1" anchored=0 body beneath='(/.*)?'
  case "$pattern" in /*) anchored=1 ;; esac
  # A pattern with a slash anywhere but its end is relative to the root, as in gitignore.
  case "${pattern%/}" in */*) anchored=1 ;; esac
  body="${pattern#/}"
  case "$body" in
    */ | */\*\*) ;;
    *) case "${body##*/}" in *'*'* | *'?'*) beneath="" ;; esac ;;
  esac
  body="${body%/}"
  # shellcheck disable=SC2016
  body="$(printf '%s' "$body" | sed -e 's/[.[\$()|+^{}]/\\&/g' \
    -e 's#\*\*/#\x01#g' -e 's#/\*\*$#\x02#' -e 's#\*#[^/]*#g' -e 's#?#[^/]#g' \
    -e 's#\x01#(.*/)?#g' -e 's#\x02#(/.*)?#')"
  if [ "$anchored" -eq 1 ]; then printf '^%s%s$' "$body" "$beneath"; else printf '(^|/)%s%s$' "$body" "$beneath"; fi
}

patterns=()
owner_lists=()
# `|| [ -n "$pattern" ]` keeps a last line with no newline: plain `read` drops it.
while read -r pattern rest || [ -n "${pattern:-}" ]; do
  case "${pattern:-}" in '' | '#'*) continue ;; esac
  patterns+=("$(glob_to_regex "$pattern")")
  # A line with no owners un-owns the paths it matches; it still wins for them.
  owner_lists+=("${rest%%#*}")
done <"$file"

owners=""
while IFS= read -r path; do
  [ -n "$path" ] || continue
  decided=""
  for index in "${!patterns[@]}"; do
    if printf '%s\n' "$path" | grep -cE -- "${patterns[$index]}" >/dev/null; then decided="${owner_lists[$index]}"; fi
  done
  owners="$owners $decided"
done

# Once each, in the order first seen. Split on purpose, with globbing off: an owner is one word.
set -f
# shellcheck disable=SC2086
printf '%s\n' $owners | awk 'NF && !seen[$0]++' | tr '\n' ' ' | sed 's/ $//'
