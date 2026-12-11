#!/usr/bin/env bash

set -uo pipefail

RESET=$'\033[0m'
CYAN=$'\033[36m'
BLUE=$'\033[34m'
GRAY=$'\033[90m'
YELLOW=$'\033[33m'
ORANGE="$YELLOW"
GREEN=$'\033[32m'
RED=$'\033[31m'
PURPLE=$'\033[35m'
SEPARATOR=" │ "

BAR_WIDTH=10
# At or below this much context left, suggest saving a handoff before compaction.
HANDOFF_HINT_THRESHOLD=20

if [[ "${COLORTERM:-}" == truecolor || "${COLORTERM:-}" == 24bit ]]; then
  ORANGE=$'\033[38;2;255;140;0m'
  PURPLE=$'\033[38;2;114;102;234m'
fi

exit_with_message() {
  printf '%s%s%s\n' "$GRAY" "$1" "$RESET"
  exit 0
}

read_session() {
  local parsed
  parsed="$(jq -r '
    def text: if type == "string" then gsub("[[:cntrl:]]"; "") else "" end;
    def whole: if type == "number" then floor | [[., 0] | max, 1000000000000] | min else 0 end;
    def optional_percentage: if type == "number" then whole else -1 end;
    (.model.display_name | text),
    (.context_window.used_percentage | whole),
    (.context_window.context_window_size | whole),
    (.cost.total_cost_usd | if type == "number" then . * 100 + 0.5 else 0 end | whole),
    (.cost.total_duration_ms | whole),
    (.cost.total_lines_added | whole),
    (.cost.total_lines_removed | whole),
    (.rate_limits.five_hour.used_percentage | optional_percentage),
    (.rate_limits.seven_day.used_percentage | optional_percentage),
    (.workspace.current_dir | text),
    (.worktree.name | text),
    (.agent.name | text)
  ' 2>/dev/null)" || return 1
  [[ -n "$parsed" ]] || return 1

  {
    IFS= read -r model
    IFS= read -r context_percentage
    IFS= read -r context_size
    IFS= read -r cost_cents
    IFS= read -r duration_milliseconds
    IFS= read -r lines_added
    IFS= read -r lines_removed
    IFS= read -r five_hour_percentage
    IFS= read -r seven_day_percentage
    IFS= read -r directory
    IFS= read -r worktree
    IFS= read -r agent
  } <<< "$parsed"
  return 0
}

read_git_status() {
  local status line commit=""
  branch=""
  is_dirty=false

  [[ -d "$directory" ]] || return 0
  status="$(git --no-optional-locks -c core.fsmonitor=false -C "$directory" \
    status --porcelain=v2 --branch --untracked-files=normal 2>/dev/null)" || return 0

  while IFS= read -r line; do
    case "$line" in
      "# branch.oid "*) commit="${line#\# branch.oid }" ;;
      "# branch.head "*) branch="${line#\# branch.head }" ;;
      "#"*) ;;
      ?*) is_dirty=true ;;
    esac
  done <<< "$status"

  if [[ "$branch" == "(detached)" ]]; then
    branch="${commit:0:7}"
  fi
  branch="${branch//[[:cntrl:]]/}"
}

remaining_color() {
  if (( $1 <= 10 )); then printf '%s' "$RED"; return; fi
  if (( $1 <= 30 )); then printf '%s' "$ORANGE"; return; fi
  if (( $1 <= 50 )); then printf '%s' "$YELLOW"; return; fi
  printf '%s' "$GREEN"
}

render_bar() {
  local filled=$(( ($1 * BAR_WIDTH + 99) / 100 )) color="$2" index filled_blocks="" empty_blocks=""

  for (( index = 0; index < BAR_WIDTH; index++ )); do
    if (( index < filled )); then filled_blocks+="█"; else empty_blocks+="░"; fi
  done
  printf '%s%s%s%s%s' "$color" "$filled_blocks" "$GRAY" "$empty_blocks" "$RESET"
}

render_context() {
  local remaining=$(( 100 - context_percentage )) color
  if (( remaining < 0 )); then remaining=0; fi
  color="$(remaining_color "$remaining")"

  render_bar "$remaining" "$color"
  printf ' %s%d%% left%s' "$color" "$remaining" "$RESET"
  if (( remaining <= 10 )); then printf ' %s⚠%s' "$RED" "$RESET"; fi
  if (( remaining <= HANDOFF_HINT_THRESHOLD )); then printf ' %s→ /handoff create%s' "$color" "$RESET"; fi

  if [[ "$model" == *[Cc]ontext* ]]; then return; fi
  if (( context_size >= 1000000 )); then
    printf ' %s%dM%s' "$GRAY" $(( context_size / 1000000 )) "$RESET"
  elif (( context_size >= 1000 )); then
    printf ' %s%dk%s' "$GRAY" $(( context_size / 1000 )) "$RESET"
  fi
}

render_cost() {
  local color="$YELLOW"
  if (( cost_cents <= 0 )); then color="$GRAY"; fi
  if (( cost_cents >= 1000 )); then color="$RED"; fi
  printf '%s$%d.%02d%s' "$color" $(( cost_cents / 100 )) $(( cost_cents % 100 )) "$RESET"
}

render_duration() {
  local seconds=$(( duration_milliseconds / 1000 ))
  if (( seconds <= 0 )); then return; fi
  if (( seconds >= 3600 )); then
    printf '%s%dh%dm%s' "$GRAY" $(( seconds / 3600 )) $(( seconds % 3600 / 60 )) "$RESET"
    return
  fi
  printf '%s%dm%ds%s' "$GRAY" $(( seconds / 60 )) $(( seconds % 60 )) "$RESET"
}

render_rate_limit() {
  local label="$1" percentage="$2" color="$GRAY"
  if (( percentage < 0 )); then return; fi
  if (( percentage >= 80 )); then color="$RED"; fi
  printf '%s%s:%d%%%s' "$color" "$label" "$percentage" "$RESET"
}

render_rate_limits() {
  local five_hour seven_day
  five_hour="$(render_rate_limit 5h "$five_hour_percentage")"
  seven_day="$(render_rate_limit 7d "$seven_day_percentage")"
  printf '%s' "$five_hour"
  if [[ -n "$five_hour" && -n "$seven_day" ]]; then printf ' '; fi
  printf '%s' "$seven_day"
}

render_branch() {
  if [[ -z "$branch" ]]; then return; fi
  printf '%s%s' "$GRAY" "$branch"
  if [[ "$is_dirty" == true ]]; then printf '*'; fi
  printf '%s' "$RESET"
}

render_lines() {
  if (( lines_added <= 0 && lines_removed <= 0 )); then return; fi
  printf '%s+%d%s/%s-%d%s' "$GREEN" "$lines_added" "$RESET" "$RED" "$lines_removed" "$RESET"
}

render_directory() {
  local name="${directory##*/}"
  if [[ -n "$directory" ]]; then printf '%s%s%s' "$BLUE" "${name:-/}" "$RESET"; fi
}

render_session_kind() {
  if [[ -n "$worktree" ]]; then
    printf '%s⚙ worktree:%s%s' "$YELLOW" "$worktree" "$RESET"
  elif [[ -n "$agent" ]]; then
    printf '%s⚙ %s%s' "$YELLOW" "$agent" "$RESET"
  fi
}

print_line() {
  local section line=""
  for section in "$@"; do
    if [[ -z "$section" ]]; then continue; fi
    line+="${line:+$SEPARATOR}$section"
  done
  printf '%s\n' "$line"
}

command -v jq >/dev/null || exit_with_message "statusline: jq not found"
read_session || exit_with_message "statusline: invalid session data"
read_git_status

print_line \
  "${PURPLE}◆${RESET} ${CYAN}${model:-unknown model}${RESET}" \
  "$(render_context)" \
  "$(render_cost)" \
  "$(render_duration)" \
  "$(render_rate_limits)"
print_line \
  "$(render_branch)" \
  "$(render_lines)" \
  "$(render_directory)" \
  "$(render_session_kind)"
