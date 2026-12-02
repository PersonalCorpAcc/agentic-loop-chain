#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/gate/measure-change-reach/migration-is-additive.sh. Profile digest: 666d8028b8eb. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Whether a newly added migration only adds schema (feature 009 FR-003). Reads the file's added
# lines as a unified diff patch on stdin. Exits 0 and prints `additive` when it does; exits 1 and
# prints the reason when it does not.
#
# The engine is stack-neutral; what a migration looks like is the stack pack's, projected into
# the environment:
#   MIGRATION_UP          where the forward section starts
#   MIGRATION_DOWN        where the reverse section starts (its contents are drops by construction)
#   MIGRATION_DESTRUCTIVE a call that can lose or rewrite data
#   MIGRATION_COLUMN      where a statement adding a column starts
#   MIGRATION_REQUIRED    what makes that column required
#   MIGRATION_DEFAULT     what gives it a default
#   MIGRATION_END         where a statement ends (default: a line ending in `;` or `)`)
# With no forward-section pattern nothing is additive: a pack that has not described its
# migrations never lowers a reach.

set -euo pipefail

if [ -z "${MIGRATION_UP:-}" ] || [ -z "${MIGRATION_DESTRUCTIVE:-}" ]; then
  echo "this stack pack does not describe its migrations"
  exit 1
fi

# Added lines only, without their `+`. A required column is read as one statement: the lines
# from where it starts to the line that ends it.
sed -n 's/^+//p' | awk \
  -v up="$MIGRATION_UP" -v down="${MIGRATION_DOWN:-}" -v destructive="$MIGRATION_DESTRUCTIVE" \
  -v column="${MIGRATION_COLUMN:-}" -v required="${MIGRATION_REQUIRED:-}" \
  -v default_marker="${MIGRATION_DEFAULT:-}" -v statement_end="${MIGRATION_END:-[;)][[:space:]]*\$}" '
  $0 ~ up { in_up = 1; seen_up = 1; next }
  down != "" && $0 ~ down { in_up = 0; next }
  !in_up { next }
  $0 ~ destructive { reason = "the forward section calls something that can lose data: " $0; exit }
  column != "" && $0 ~ column { statement = ""; open = 1 }
  open { statement = statement " " $0 }
  open && $0 ~ statement_end {
    open = 0
    if (required != "" && statement ~ required && (default_marker == "" || statement !~ default_marker)) {
      reason = "the forward section adds a required column with no default"; exit
    }
  }
  END {
    if (reason == "" && !seen_up) reason = "no forward section in the added lines"
    if (reason != "") { print reason; exit 1 }
    print "additive"
  }
'
