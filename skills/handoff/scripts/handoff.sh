#!/usr/bin/env bash
# Locates, writes, reads, lists and checks handoffs for the /handoff skill.
# Every handoff file operation goes through this script, so the skill needs no
# other permission to touch ~/.claude/projects. Must stay compatible with bash 3.2.

set -euo pipefail

readonly ALLOWED_STATUSES="in-progress blocked done"
readonly REQUIRED_FIELDS="title branch commit"
readonly STAMPED_FIELDS="created project branch commit"
readonly HANDOFF_FILE_PATTERN='^handoff-[0-9]{8}-[0-9]{6}\.md$'
readonly TIMESTAMP_PATTERN='^[0-9]{8}-[0-9]{6}$'
readonly TIMESTAMP_QUERY_PATTERN='^[0-9]{1,8}(-[0-9]{0,6})?$'

fail() {
  local exit_code=$1
  shift
  printf 'handoff: %s\n' "$*" >&2
  exit "$exit_code"
}

usage() {
  cat >&2 <<'EOF'
usage: handoff.sh directory
       handoff.sh save < handoff.md
       handoff.sh show <file>
       handoff.sh latest
       handoff.sh find <timestamp-prefix | words from the title>
       handoff.sh list
       handoff.sh summary
       handoff.sh drift <file>
EOF
  exit 2
}

is_git_repository() {
  git rev-parse --git-dir >/dev/null 2>&1
}

project_root() {
  git rev-parse --show-toplevel 2>/dev/null || pwd -P
}

# Mirrors how Claude Code names its per-project folder, but from the repo root so
# subdirectories of one repo share a handoff folder. LC_ALL=C makes the encoding
# byte-wise in every environment; otherwise a non-ASCII path would encode differently
# with and without a UTF-8 locale and split one project across two folders.
handoff_directory() {
  local encoded
  encoded=$(printf '%s' "$(project_root)" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')
  printf '%s/.claude/projects/%s/handoff\n' "$HOME" "$encoded"
}

current_branch() {
  if ! is_git_repository; then
    echo none
    return 0
  fi
  if git symbolic-ref --quiet --short HEAD 2>/dev/null; then
    return 0
  fi
  echo detached
}

current_commit() {
  git rev-parse --verify --quiet HEAD 2>/dev/null || echo none
}

lowercase() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

has_closed_frontmatter() {
  local file=$1
  [[ "$(head -n 1 "$file")" == "---" ]] || return 1
  awk 'NR > 1 && $0 == "---" { closed = 1; exit } END { exit !closed }' "$file"
}

# Prints the value of key from the first frontmatter block, splitting on the first ": ".
read_field() {
  local file=$1 key=$2
  awk -v key="$key" '
    NR == 1 { if ($0 != "---") { exit } next }
    $0 == "---" { closed = 1; exit }
    !found && index($0, key ": ") == 1 { value = substr($0, length(key) + 3); found = 1 }
    END { if (!closed || !found) exit 1; print value }
  ' "$file"
}

validate_frontmatter() {
  local file=$1 field value
  if ! has_closed_frontmatter "$file"; then
    echo "no closed frontmatter block"
    return 1
  fi
  for field in $REQUIRED_FIELDS; do
    if ! value=$(read_field "$file" "$field"); then
      echo "missing $field"
      return 1
    fi
    if [[ -z "$value" ]]; then
      echo "empty $field"
      return 1
    fi
  done
}

report_malformed() {
  printf 'malformed handoff: %s: %s\n' "$1" "$2" >&2
}

timestamp_of() {
  local name
  name=$(basename "$1")
  name=${name#handoff-}
  printf '%s\n' "${name%.md}"
}

handoff_files_newest_first() {
  local directory file
  directory=$(handoff_directory)
  [[ -d "$directory" ]] || return 0
  for file in "$directory"/handoff-*.md; do
    # ${file##*/}, not basename: this runs once per handoff, and the session-start hook needs it fast.
    if [[ -f "$file" && "${file##*/}" =~ $HANDOFF_FILE_PATTERN ]]; then
      printf '%s\n' "$file"
    fi
  done | sort -r
}

save_handoff() {
  [[ $# -eq 0 ]] || usage
  local input field timestamp offset created stamped_lines directory target title status
  # Global, because the EXIT trap runs after this function's locals are gone.
  save_input_file=$(mktemp)
  trap 'rm -f "$save_input_file"' EXIT
  input=$save_input_file
  cat >"$input"

  has_closed_frontmatter "$input" || fail 2 "input has no closed frontmatter block"
  title=$(read_field "$input" title) || fail 2 "input is missing title"
  [[ -n "$title" ]] || fail 2 "input has an empty title"
  status=$(read_field "$input" status) || fail 2 "input is missing status"
  [[ " $ALLOWED_STATUSES " == *" $status "* ]] ||
    fail 2 "status must be one of: $ALLOWED_STATUSES (got '$status')"
  for field in $STAMPED_FIELDS; do
    if read_field "$input" "$field" >/dev/null; then
      fail 2 "input must not set $field; save fills it in"
    fi
  done

  # HANDOFF_TIMESTAMP (YYYYMMDD-HHMMSS) pins "now"; only the tests set it.
  timestamp=${HANDOFF_TIMESTAMP:-$(date +%Y%m%d-%H%M%S)}
  [[ "$timestamp" =~ $TIMESTAMP_PATTERN ]] || fail 2 "bad HANDOFF_TIMESTAMP: $timestamp"
  offset=$(date +%z)
  created="${timestamp:0:4}-${timestamp:4:2}-${timestamp:6:2}T${timestamp:9:2}:${timestamp:11:2}:${timestamp:13:2}${offset}"
  stamped_lines=$(printf 'created: %s\nproject: %s\nbranch: %s\ncommit: %s' \
    "$created" "$(project_root)" "$(current_branch)" "$(current_commit)")

  directory=$(handoff_directory)
  target="$directory/handoff-$timestamp.md"
  mkdir -p "$directory"
  [[ ! -e "$target" ]] || fail 1 "$target already exists; wait a second and save again"

  # noclobber makes the write fail rather than overwrite if a file appears in between.
  set -o noclobber
  STAMPED_LINES="$stamped_lines" awk '
    NR > 1 && !inserted && $0 == "---" { print ENVIRON["STAMPED_LINES"]; inserted = 1 }
    { print }
  ' "$input" >"$target" || fail 1 "could not write $target"
  printf '%s\n' "$target"
}

show_handoff() {
  [[ $# -eq 1 ]] || usage
  local path=$1 directory parent
  [[ "$(basename "$path")" =~ $HANDOFF_FILE_PATTERN ]] || fail 2 "not a handoff file name: $path"
  directory=$(handoff_directory)
  [[ -d "$directory" ]] || fail 1 "no handoffs for $(project_root)"
  parent=$(cd "$(dirname "$path")" 2>/dev/null && pwd -P) ||
    fail 2 "refusing path outside handoff folder: $path"
  [[ "$parent" == "$(cd "$directory" && pwd -P)" ]] ||
    fail 2 "refusing path outside handoff folder: $path"
  [[ -f "$path" ]] || fail 1 "no such handoff: $path"
  cat "$path"
}

latest_handoff() {
  [[ $# -eq 0 ]] || usage
  local files
  files=$(handoff_files_newest_first)
  [[ -n "$files" ]] || fail 1 "no handoffs for $(project_root)"
  printf '%s\n' "${files%%$'\n'*}"
}

# True when every word appears somewhere in the title, in any order, ignoring case.
title_has_all_words() {
  local lowercase_title word
  lowercase_title=$(lowercase "$1")
  shift
  for word in "$@"; do
    [[ "$lowercase_title" == *"$(lowercase "$word")"* ]] || return 1
  done
}

find_handoff() {
  [[ $# -gt 0 ]] || usage
  local query="$*" file reason title matches="" match_count=0
  local -a query_words
  # read splits on whitespace without globbing, so a quoted multi-word argument works too.
  read -r -a query_words <<<"$query"
  [[ ${#query_words[@]} -gt 0 ]] || usage
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    # A number can be a timestamp prefix or a title word ("Fix 404"), so try both.
    if [[ "$query" =~ $TIMESTAMP_QUERY_PATTERN && "$(timestamp_of "$file")" == "$query"* ]]; then
      matches="$matches$file"$'\n'
      match_count=$((match_count + 1))
      continue
    fi
    if ! reason=$(validate_frontmatter "$file"); then
      report_malformed "$file" "$reason"
      continue
    fi
    title=$(read_field "$file" title)
    title_has_all_words "$title" "${query_words[@]}" || continue
    matches="$matches$file"$'\n'
    match_count=$((match_count + 1))
  done <<<"$(handoff_files_newest_first)"

  [[ $match_count -gt 0 ]] || fail 1 "no handoff matches: $query"
  printf '%s' "$matches"
  [[ $match_count -eq 1 ]] || exit 3
}

list_handoffs() {
  [[ $# -eq 0 ]] || usage
  local files file reason status
  files=$(handoff_files_newest_first)
  if [[ -z "$files" ]]; then
    echo "no handoffs for $(project_root)"
    return 0
  fi
  printf '%-15s  %-11s  %-20s  %s\n' TIMESTAMP STATUS BRANCH TITLE
  while IFS= read -r file; do
    if ! reason=$(validate_frontmatter "$file"); then
      report_malformed "$file" "$reason"
      continue
    fi
    status=$(read_field "$file" status) || status="-"
    printf '%-15s  %-11s  %-20s  %s\n' "$(timestamp_of "$file")" "$status" \
      "$(read_field "$file" branch)" "$(read_field "$file" title)"
  done <<<"$files"
}

# One tab-separated line for the session-start hook: count, then the newest handoff's
# timestamp, status and title. Parses only the newest file, so it stays fast however many
# handoffs pile up.
summarize_handoffs() {
  [[ $# -eq 0 ]] || usage
  local files newest reason status file_count
  files=$(handoff_files_newest_first)
  [[ -n "$files" ]] || fail 1 "no handoffs for $(project_root)"
  newest=${files%%$'\n'*}
  reason=$(validate_frontmatter "$newest") || fail 1 "malformed handoff: $newest: $reason"
  status=$(read_field "$newest" status) || status="-"
  file_count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')
  printf '%s\t%s\t%s\t%s\n' "$file_count" "$(timestamp_of "$newest")" "$status" \
    "$(read_field "$newest" title)"
}

# Compares against the saved branch, not HEAD, so switching branches is never
# mistaken for rewritten history.
check_drift() {
  [[ $# -eq 1 ]] || usage
  local file=$1 reason saved_branch saved_commit branch_now reference commit_count finding_count=0
  [[ -f "$file" ]] || fail 1 "no such handoff: $file"
  reason=$(validate_frontmatter "$file") || fail 1 "malformed handoff: $file: $reason"
  saved_branch=$(read_field "$file" branch)
  saved_commit=$(read_field "$file" commit)

  if [[ "$saved_branch" == none ]] || ! is_git_repository; then
    echo "drift not checked: not a git repository"
    return 0
  fi

  branch_now=$(current_branch)
  if [[ "$saved_branch" != detached && "$branch_now" != "$saved_branch" ]]; then
    echo "branch changed: $saved_branch -> $branch_now"
    finding_count=$((finding_count + 1))
  fi

  if [[ "$saved_commit" != none ]]; then
    reference=""
    if [[ "$saved_branch" == detached ]]; then
      reference=HEAD
    elif git show-ref --verify --quiet "refs/heads/$saved_branch"; then
      reference=$saved_branch
    else
      echo "saved branch no longer exists: $saved_branch"
      finding_count=$((finding_count + 1))
    fi

    if [[ -n "$reference" ]]; then
      if ! git cat-file -e "$saved_commit^{commit}" 2>/dev/null ||
        ! git merge-base --is-ancestor "$saved_commit" "$reference" 2>/dev/null; then
        echo "history rewritten: saved commit ${saved_commit:0:7} is not on $reference"
        finding_count=$((finding_count + 1))
      else
        commit_count=$(git rev-list --count "$saved_commit..$reference")
        if [[ $commit_count -gt 0 ]]; then
          echo "$commit_count commits since handoff on $reference"
          finding_count=$((finding_count + 1))
        fi
      fi
    fi
  fi

  if [[ -n "$(git status --porcelain)" ]]; then
    echo "uncommitted changes present"
    finding_count=$((finding_count + 1))
  fi

  if [[ $finding_count -eq 0 ]]; then
    echo "no drift"
  fi
}

main() {
  local subcommand=${1:-}
  if [[ $# -gt 0 ]]; then
    shift
  fi
  case "$subcommand" in
    directory)
      [[ $# -eq 0 ]] || usage
      handoff_directory
      ;;
    save) save_handoff "$@" ;;
    show) show_handoff "$@" ;;
    latest) latest_handoff "$@" ;;
    find) find_handoff "$@" ;;
    list) list_handoffs "$@" ;;
    summary) summarize_handoffs "$@" ;;
    drift) check_drift "$@" ;;
    *) usage ;;
  esac
}

main "$@"
