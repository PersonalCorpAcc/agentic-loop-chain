#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/stages/stages.sh. Profile digest: 785a8c606d65. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# What promotion and synchronisation both ask of a stage, written once (deep review X-07). Sourced,
# never run. promote-change.sh and sync-stages.sh each carried their own copy.

# patch_ids_of <ref> <limit>: the patch-id of each of the newest <limit> commits reachable from
# <ref>, one per line. A patch-id is the content, so the same change cherry-picked, rebased or
# squashed answers the same on both sides of a promotion -- which is what "already present" has to
# mean. A comparison by sha would report every promoted change as missing, and a comparison by
# message would call two different fixes with the same subject the same commit (FR-032).
patch_ids_of() {
  local ref="$1" limit="$2" sha
  git log --format=%H "$ref" 2>/dev/null | head -n "$limit" | while read -r sha; do
    git show "$sha" 2>/dev/null | git patch-id --stable 2>/dev/null | cut -d' ' -f1
  done
}
