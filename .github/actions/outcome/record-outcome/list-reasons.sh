#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/outcome/record-outcome/list-reasons.sh. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
# Every outcome reason written anywhere in the installed actions and workflows, one per line,
# sorted and unique. The route matrix and the package's own test both read this list and check it
# against REASONS in record-outcome.sh, so the two checks cannot drift apart again (feature 007
# QA-12: the test read only `reason:` inputs and the matrix only shell literals).
#
# Usage: list-reasons.sh [actions directory] [workflows directory]
# Defaults are this file's neighbours, which is the layout in both the package and a consumer.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTIONS="${1:-${HERE%/actions/*}/actions}"
WORKFLOWS="${2:-${HERE%/actions/*}/workflows}"

shopt -s nullglob
mapfile -t shell_files < <(find "${ACTIONS}" -type f -name '*.sh' | sort)
mapfile -t yaml_files < <(find "${ACTIONS}" -type f -name '*.yml' | sort)
yaml_files+=("${WORKFLOWS}"/*.yml "${WORKFLOWS}"/*.md)

{
  # `reason=<code>` in an outcome line, wherever it is written. The matrix and this file are
  # excluded by name: they name codes in their own prose.
  if [ "${#shell_files[@]}" -gt 0 ] || [ "${#yaml_files[@]}" -gt 0 ]; then
    grep -hoE --exclude='verify-route-matrix.sh' --exclude='list-reasons.sh' 'reason=[a-z][a-z-]*' \
      "${shell_files[@]}" "${yaml_files[@]}" 2>/dev/null | sed 's/^reason=//' || true
  fi
  # A shell file assigns its reason to a variable, or hands it to a helper, and writes it later.
  if [ "${#shell_files[@]}" -gt 0 ]; then
    grep -hoE --exclude='verify-route-matrix.sh' --exclude='list-reasons.sh' 'reason="[a-z][a-z-]*"|skipped_because "[a-z][a-z-]*"' \
      "${shell_files[@]}" 2>/dev/null | sed -e 's/^skipped_because //' -e 's/^reason=//' -e 's/"//g' || true
  fi
  # A workflow step hands its reason to record-outcome as an input: `reason: <code>`.
  if [ "${#yaml_files[@]}" -gt 0 ]; then
    grep -hoE '^[[:space:]]+reason: [a-z][a-z-]+[[:space:]]*$' "${yaml_files[@]}" 2>/dev/null |
      sed -E 's/^[[:space:]]+reason: //; s/[[:space:]]+$//' || true
  fi
  # Or as an expression that chooses one: `reason: ${{ a == 'x' && 'code' || 'other' }}`. Every
  # quoted literal in it is a reason it may write, except the operands of a comparison, which are
  # values it reads. Two reasons were written only this way and were missing from the list, so the
  # step failed on exactly the runs that failed (FR-161, 30/11/2026).
  if [ "${#yaml_files[@]}" -gt 0 ]; then
    grep -hE '^[[:space:]]+reason: "?[$][{][{]' "${yaml_files[@]}" 2>/dev/null |
      sed -E "s/(==|!=)[[:space:]]*'[^']*'//g; s/'[^']*'[[:space:]]*(==|!=)//g" |
      grep -oE "'[a-z][a-z-]*'" | tr -d "'" || true
  fi
} | tr -d '\r' | sort -u
