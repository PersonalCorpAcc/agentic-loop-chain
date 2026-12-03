#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/audit/collect-doc-drift/collect-doc-drift.sh. Profile digest: 80ad1671f90b. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# The documentation audit's facts, computed before its agent starts (feature 009 FR-028).
#
# Reads every Markdown file in the repository and reports two kinds of drift, both decidable
# without a model:
#   broken links   a relative link or reference definition whose target is not in the tree
#   missing paths  a backticked repository path (`src/app/main.ts`, `./docs/x.md`) that is not
#                  in the tree
#
# A backticked span is a repository path only when it looks like one: no spaces or pattern
# characters, a slash in it, and either an explicit `./` or `../` start or a first segment that
# exists at the repository root or beside the document. `owner/repo`, `text/plain` and
# `feature/branch` therefore never count, and a document's own folder stays the reference for
# what it cites. Fenced code blocks are skipped; links inside a code span are not links.
#
# Reads: ROOT (default .), OUTPUT (default /tmp/gh-aw/agent/doc-drift.json), IGNORE (glob
#        patterns, one per line or comma separated, matched against the document's path),
#        MAX_FINDINGS (per kind, default 200).
# Writes: OUTPUT as JSON, and findings=, broken-links=, missing-paths=, documents= to
#         GITHUB_OUTPUT. Never fails on what it finds; only a missing ROOT is an error.
set -euo pipefail

root="${ROOT:-.}"
output="${OUTPUT:-/tmp/gh-aw/agent/doc-drift.json}"
max="${MAX_FINDINGS:-200}"
case "$max" in '' | *[!0-9]*) max=200 ;; esac
[ -d "$root" ] || { echo "::error::collect-doc-drift: ROOT '$root' is not a directory" >&2; exit 1; }
root="$(cd "$root" && pwd)"

ignores=()
while IFS= read -r pattern; do
  pattern="${pattern#"${pattern%%[![:space:]]*}"}"
  pattern="${pattern%"${pattern##*[![:space:]]}"}"
  [ -n "$pattern" ] && ignores+=("$pattern")
done < <(printf '%s\n' "${IGNORE:-}" | tr ',' '\n')

ignored() {
  local candidate="$1" pattern
  for pattern in "${ignores[@]+"${ignores[@]}"}"; do
    # shellcheck disable=SC2053 # the pattern is a glob on purpose
    [[ "$candidate" == $pattern ]] && return 0
  done
  return 1
}

# The documents: what git tracks when this is a work tree (ignored files are not the
# repository's), otherwise every Markdown file outside dependency and VCS folders.
list_documents() {
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$root" ls-files -- '*.md' '*.markdown'
  else
    (cd "$root" && find . \( -name node_modules -o -name .git \) -prune -o -type f \( -name '*.md' -o -name '*.markdown' \) -print | sed 's|^\./||')
  fi
}

# One line per candidate: kind <TAB> line <TAB> target. Code fences are skipped, and a code
# span is blanked before links are read, so a link written as code is not a link.
extract() {
  awk '
    { sub(/\r$/, "") }
    /^ ? ? ?(```|~~~)/ { fenced = !fenced; next }
    fenced { next }
    {
      line = $0
      rest = line
      blanked = ""
      while (match(rest, /`[^`]+`/)) {
        span = substr(rest, RSTART + 1, RLENGTH - 2)
        printf "cite\t%d\t%s\n", NR, span
        pad = sprintf("%" RLENGTH "s", "")
        blanked = blanked substr(rest, 1, RSTART - 1) pad
        rest = substr(rest, RSTART + RLENGTH)
      }
      line = blanked rest
      if (match(line, /^ ? ? ?\[[^]]+\]:[ \t]+[^ \t]+/)) {
        def = substr(line, RSTART, RLENGTH)
        sub(/^[^]]*\]:[ \t]+/, "", def)
        printf "link\t%d\t%s\n", NR, def
        next
      }
      rest = line
      while (match(rest, /\]\([^)]*\)/)) {
        target = substr(rest, RSTART + 2, RLENGTH - 3)
        printf "link\t%d\t%s\n", NR, target
        rest = substr(rest, RSTART + RLENGTH)
      }
    }
  ' "$1"
}

# A link target as a path, or nothing when it is not a local link.
link_path() {
  local target="$1"
  target="${target#"${target%%[![:space:]]*}"}"
  case "$target" in
    '<'*) target="${target#<}"; target="${target%%>*}" ;;
    *) target="${target%% *}" ;;
  esac
  target="${target%%#*}"
  target="${target%%\?*}"
  [ -n "$target" ] || return 0
  # A scheme (https:, mailto:, data:) is not a file in this repository.
  [[ "$target" =~ ^[A-Za-z][A-Za-z0-9+.-]*: ]] && return 0
  target="${target//%20/ }"
  printf '%s' "$target"
}

# A backticked span as a repository path, or nothing when it does not look like one.
cited_path() {
  local span="$1" directory="$2" first
  # A line reference is still the file.
  [[ "$span" =~ ^(.*):[0-9]+(-[0-9]+)?$ ]] && span="${BASH_REMATCH[1]}"
  [[ "$span" =~ ^[A-Za-z0-9_./@+-]+$ ]] || return 0
  [[ "$span" == */* ]] || return 0
  case "$span" in /* | -* | *//*) return 0 ;; esac
  span="${span%/}"
  case "$span" in
    ./* | ../*) printf '%s' "$span"; return 0 ;;
  esac
  first="${span%%/*}"
  if [ -e "$root/$first" ] || [ -e "$root/$directory/$first" ]; then printf '%s' "$span"; fi
}

exists_from() {
  local path="$1" directory="$2"
  case "$path" in
    /*) [ -e "$root$path" ] ;;
    *) [ -e "$root/$directory/$path" ] ;;
  esac
}

findings="$(mktemp)"
seen="$(mktemp)"
trap 'rm -f "$findings" "$seen"' EXIT
documents=0

while IFS= read -r document; do
  [ -n "$document" ] || continue
  [ -f "$root/$document" ] || continue
  ignored "$document" && continue
  documents=$((documents + 1))
  directory="$(dirname "$document")"
  while IFS=$'\t' read -r kind line target; do
    case "$kind" in
      link)
        path="$(link_path "$target")"
        [ -n "$path" ] || continue
        exists_from "$path" "$directory" && continue
        ;;
      cite)
        path="$(cited_path "$target" "$directory")"
        [ -n "$path" ] || continue
        # From the document's folder for an explicit relative path; otherwise from the root
        # or the document's folder, whichever has it.
        case "$path" in
          ./* | ../*) exists_from "$path" "$directory" && continue ;;
          *) { [ -e "$root/$path" ] || exists_from "$path" "$directory"; } && continue ;;
        esac
        ;;
      *) continue ;;
    esac
    key="${kind}"$'\t'"${document}"$'\t'"${path}"
    grep -qxF -- "$key" "$seen" && continue
    printf '%s\n' "$key" >>"$seen"
    printf '%s\t%s\t%s\t%s\n' "$kind" "$document" "$line" "$path" >>"$findings"
  done < <(extract "$root/$document")
done < <(list_documents)

mkdir -p "$(dirname "$output")"
jq -R -s --argjson max "$max" --argjson documents "$documents" '
  [split("\n")[] | select(. != "") | split("\t") | {kind: .[0], file: .[1], line: (.[2] | tonumber), path: .[3]}] as $all
  | ($all | map(select(.kind == "link") | {file, line, target: .path})) as $links
  | ($all | map(select(.kind == "cite") | {file, line, path})) as $paths
  | {
      documents_scanned: $documents,
      broken_links: $links[:$max],
      broken_links_total: ($links | length),
      missing_paths: $paths[:$max],
      missing_paths_total: ($paths | length)
    }
' "$findings" >"$output"

links="$(jq '.broken_links_total' "$output")"
paths="$(jq '.missing_paths_total' "$output")"
{
  printf 'documents=%s\n' "$documents"
  printf 'broken-links=%s\n' "$links"
  printf 'missing-paths=%s\n' "$paths"
  printf 'findings=%s\n' "$((links + paths))"
} >>"${GITHUB_OUTPUT:-/dev/null}"
echo "Scanned ${documents} Markdown documents: ${links} broken relative links, ${paths} cited paths that no longer exist. Wrote ${output}."
