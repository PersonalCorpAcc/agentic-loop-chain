#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/sweeps/merge-unarmed-syncs.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The belt's sweep for synchronisations the forge would not arm: an open sync pull request into a
# stage the profile lets the loop merge into unattended, with no auto-merge armed and reported
# clean by the forge (its checks green, no conflict), is merged here, as a merge commit.
#
# sync-stages arms auto-merge on a synchronisation wherever `autoMerge` permits (FR-086, FR-080),
# and the forge refuses to arm it on a branch with no protection rules, so on such a stage the
# pull request waited for a person every time a stage moved (Software Factory Manager #647,
# 02/12/2026). This merges what the armed auto-merge would have merged, under the same policy and
# nothing more: a stage the profile does not list, or a mode of off, is left for a person, and a
# protected stage never reaches here, because auto-merge was armed there and the forge's rules
# decide.
#
# Only the loop's own synchronisations, by the marker only sync-stages writes. A merge commit,
# never a squash or a rebase: the merge is the repair.
#
# Reads: REPO, GH_TOKEN, AUTO_MERGE_MODE, AUTO_MERGE_TARGETS (comma-separated stages).
# Prints one line per pull request it merged.
set -euo pipefail

# shellcheck source=SCRIPTDIR/../../lib/markers/markers.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/markers/markers.sh"

if [ "${AUTO_MERGE_MODE:-off}" = off ] || [ -z "${AUTO_MERGE_TARGETS:-}" ]; then
  echo "The profile merges into no stage unattended; synchronisations wait for a person."
  exit 0
fi

gh pr list --repo "$REPO" --state open --limit 100 --json number,author,body,baseRefName,mergeStateStatus,autoMergeRequest \
  --jq "${MARKERS_JQ} .[]
    | select(.author.is_bot // false)
    | select([(.body // \"\") | marker_values(\"sync-pr\")] | length > 0)
    | select(.mergeStateStatus == \"CLEAN\" and .autoMergeRequest == null)
    | [.number, .baseRefName] | @tsv" 2>/dev/null |
  while IFS=$'\t' read -r pr base; do
    base="${base%$'\r'}"
    case "$pr" in '' | *[!0-9]*) continue ;; esac
    case ",${AUTO_MERGE_TARGETS}," in
      *",${base},"*) ;;
      *) continue ;;
    esac
    if gh pr merge "$pr" --repo "$REPO" --merge >/dev/null 2>&1; then
      echo "Merged #${pr} into ${base}: a synchronisation the profile lets the loop merge, clean, that the forge would not arm."
    else
      echo "::warning::Could not merge #${pr}; the next sweep will try again."
    fi
  done
