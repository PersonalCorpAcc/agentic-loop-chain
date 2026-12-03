#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/belt/merge-dependency-updates/merge-dependency-updates.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Dependency updates nobody has to merge by hand (feature 009 FR-021). The belt arms the forge's
# own auto-merge, with the profile's merge method, on a Dependabot pull request that qualifies;
# the forge then merges it once its required checks and rules are satisfied, and never before.
# Nothing here merges, approves or loosens a rule: it only says "merge when allowed".
#
# A pull request qualifies only when every one of these holds:
#   - Dependabot opened it, and every commit on it is Dependabot's (a person's push makes it
#     somebody's change, which the gate or a person decides);
#   - its base is one this repository already merges into unattended (AUTO_MERGE_TARGETS);
#   - it carries no HOLD_LABEL;
#   - its version change is within DEPENDENCY_SCOPE: `patch` takes x.y.Z only, `minor` takes x.Y.z
#     too; a major update, or a title the version cannot be read from, is a person's.
#
# Environment: REPO, GH_TOKEN (the App's), DEPENDENCY_SCOPE (off, patch or minor),
# AUTO_MERGE_TARGETS (comma separated), MERGE_METHOD, HOLD_LABEL.

set -euo pipefail
case "${DEPENDENCY_SCOPE:-off}" in patch | minor) ;; *) echo "Dependency updates are not merged unattended here."; exit 0 ;; esac
case "${MERGE_METHOD:-}" in squash | merge | rebase) ;; *) echo "::warning::merge-dependency-updates: '${MERGE_METHOD:-}' is not a merge method; nothing armed."; exit 0 ;; esac

targets="$(printf '%s\n' "${AUTO_MERGE_TARGETS:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep . || true)"
[ -n "$targets" ] || { echo "No base merges unattended here, so no dependency update is armed."; exit 0; }

# The version change in a Dependabot title: "Bump x from 1.2.3 to 1.2.4", or "... from 1.2 to 1.3".
# Prints patch, minor or major; nothing when it cannot be read.
bump_kind() {
  local title="$1" from to
  from="$(sed -nE 's/.* from v?([0-9]+(\.[0-9]+){0,2}) to v?[0-9].*/\1/p' <<<"$title")"
  to="$(sed -nE 's/.* to v?([0-9]+(\.[0-9]+){0,2})([^0-9.].*)?$/\1/p' <<<"$title")"
  [ -n "$from" ] && [ -n "$to" ] || return 0
  IFS=. read -r fa fb _ <<<"$from"
  IFS=. read -r ta tb _ <<<"$to"
  if [ "${fa:-0}" != "${ta:-0}" ]; then echo major
  elif [ "${fb:-0}" != "${tb:-0}" ]; then echo minor
  else echo patch
  fi
}

if ! pulls="$(gh api "repos/$REPO/pulls?state=open&per_page=100" --paginate \
  --jq '.[] | select(.user.login == "dependabot[bot]" and .draft == false and .auto_merge == null) | [(.number | tostring), .base.ref, ([.labels[].name] | join(",")), .title] | join("\u001f")')"; then
  echo "::warning::merge-dependency-updates: the pull requests could not be read; nothing armed this sweep."
  exit 0
fi

armed=0
# A unit separator, not a tab: a tab is whitespace to `read`, so an empty labels field between two
# tabs collapsed and the title landed in `labels`.
while IFS=$'\x1f' read -r pr base labels title; do
  [ -n "$pr" ] || continue
  grep -qxF -- "$base" <<<"$targets" || { echo "#$pr: its base $base does not merge unattended here."; continue; }
  case ",$labels," in *",${HOLD_LABEL:-hold},"*) echo "#$pr: held."; continue ;; esac
  kind="$(bump_kind "$title")"
  case "$DEPENDENCY_SCOPE:$kind" in
    patch:patch | minor:patch | minor:minor) ;;
    *) echo "#$pr: a ${kind:-unreadable} update, outside '$DEPENDENCY_SCOPE'; a person's."; continue ;;
  esac
  others="$(gh api "repos/$REPO/pulls/$pr/commits?per_page=100" --paginate --jq '.[] | (.author.login // "") | select(. != "dependabot[bot]")' 2>/dev/null || echo unreadable)"
  if [ -n "$others" ]; then
    echo "#$pr: carries a commit that is not Dependabot's; a person's."
    continue
  fi
  if gh pr merge "$pr" --repo "$REPO" --auto "--$MERGE_METHOD" >/dev/null 2>&1; then
    echo "#$pr: armed to merge by $MERGE_METHOD once its checks and rules allow (a $kind update)."
    armed=$((armed + 1))
  else
    echo "::warning::#$pr: auto-merge could not be armed; the repository may not allow auto-merge."
  fi
done <<<"$pulls"
echo "merge-dependency-updates: ${armed} armed."
