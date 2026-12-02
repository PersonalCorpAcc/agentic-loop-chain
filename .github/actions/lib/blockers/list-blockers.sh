#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/blockers/list-blockers.sh. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The issues an issue body names as its blockers, one number per line, each once (FR-147).
#
# Refine writes `Blocked by #M` when order matters (feature 007 X12), but a model does not always
# write it the same way: a served repository's #293 said `**Blocked by:** #289, #290, #291, #292`, and the
# pattern every reader used (`blocked by #N`) saw no blocker at all, so implement ran on work
# whose blocker was still open (24/11/2026). Accepted: any case, markdown emphasis and a colon
# after "Blocked by", and a list joined by commas, "and", "&", a comma and "and" (`#2, and #3`) or
# a semicolon directly before the next number (`#2; #5`); a semicolon followed by words (`; see #99`)
# ends the list (docs audit, 02/12/2026). One parser, so the eligibility check, the
# held-for-blockers sweep and the orphan restart cannot disagree.
#
# Reads the body on stdin.

set -euo pipefail

grep -oiE 'blocked by[*_: ]*#[0-9]+([*_ ]*(,[*_ ]*(and|&)?|;|and|&)[*_ ]*#[0-9]+)*' | grep -oE '#[0-9]+' | tr -d '#' | sort -un || true
