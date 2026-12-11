#!/usr/bin/env bash
# Symlinks this repo's home/CLAUDE.md and skills into ~/.claude, points the
# statusLine setting at this repo's statusline, registers the handoff SessionStart
# hook, and installs a Nerd Font on macOS.
# Safe to rerun.
#
# Usage: ./install.sh

set -euo pipefail

repository_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
skills_source_directory="$repository_directory/skills"
claude_directory="$HOME/.claude"
skills_target_directory="$claude_directory/skills"
statusline_script="$repository_directory/statusline/statusline.sh"
session_start_hook_script="$repository_directory/skills/handoff/hooks/session-start.sh"
session_start_hook_matcher="startup|clear|compact"
# Seconds; a reminder must never hold up session start for long.
session_start_hook_timeout=10
settings_file="$claude_directory/settings.json"
font_cask="font-jetbrains-mono-nerd-font"
font_file="$HOME/Library/Fonts/JetBrainsMonoNerdFont-Regular.ttf"

link_sources=()
link_targets=()

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

add_link() {
  link_sources+=("$1")
  link_targets+=("$2")
}

collect_links() {
  local skill_directory skill_name

  [[ -f "$repository_directory/home/CLAUDE.md" ]] || fail "Missing $repository_directory/home/CLAUDE.md"
  [[ -d "$skills_source_directory" ]] || fail "Missing $skills_source_directory"
  # A linked skills directory would make per-skill links land in whatever it points to.
  [[ ! -L "$skills_target_directory" ]] || fail "$skills_target_directory is a symlink; expected a real directory"

  add_link "$repository_directory/home/CLAUDE.md" "$claude_directory/CLAUDE.md"

  for skill_directory in "$skills_source_directory"/*/; do
    [[ -d "$skill_directory" ]] || continue
    skill_directory="${skill_directory%/}"
    skill_name="$(basename "$skill_directory")"
    [[ "$skill_name" != "synced" ]] || fail "'synced' is reserved for skills managed by Claude"
    [[ -f "$skill_directory/SKILL.md" ]] || fail "$skill_directory has no SKILL.md"
    add_link "$skill_directory" "$skills_target_directory/$skill_name"
  done
}

is_linked_to() {
  [[ -L "$1" && "$(readlink "$1")" == "$2" ]]
}

# Checks every target before anything is changed, so a conflict cannot leave a partial install.
check_conflicts() {
  local index target has_conflicts=false

  for index in "${!link_targets[@]}"; do
    target="${link_targets[$index]}"
    if is_linked_to "$target" "${link_sources[$index]}"; then continue; fi
    if [[ ! -e "$target" && ! -L "$target" ]]; then continue; fi

    has_conflicts=true
    if [[ -L "$target" ]]; then
      printf 'CONFLICT: %s already links to %s\n' "$target" "$(readlink "$target")" >&2
    else
      printf 'CONFLICT: %s already exists and is not a symlink\n' "$target" >&2
    fi
  done

  [[ "$has_conflicts" == false ]] || fail "Nothing was changed. Compare and move the items above, then rerun."
}

# Claude Code runs these settings through a shell, so the path has to be quoted.
quoted_command() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

is_statusline_configured() {
  [[ -e "$settings_file" ]] && jq -e --arg command "$(quoted_command "$statusline_script")" \
    '.statusLine | type == "object" and .type == "command" and .command == $command' \
    "$settings_file" >/dev/null
}

has_session_start_hook_script() {
  [[ -x "$session_start_hook_script" ]]
}

is_session_start_hook_configured() {
  [[ -e "$settings_file" ]] && jq -e --arg command "$(quoted_command "$session_start_hook_script")" \
    --argjson timeout "$session_start_hook_timeout" \
    'any(.hooks.SessionStart[]? | objects | .hooks[]? | objects;
      .type == "command" and .command == $command and .timeout == $timeout)' \
    "$settings_file" >/dev/null 2>&1
}

needs_session_start_hook() {
  has_session_start_hook_script && ! is_session_start_hook_configured
}

check_settings() {
  command -v jq >/dev/null || fail "jq is required"
  [[ -x "$statusline_script" ]] || fail "$statusline_script is missing or not executable"

  if [[ ! -e "$settings_file" ]]; then
    [[ ! -L "$settings_file" ]] || fail "$settings_file is a dangling symlink"
    return
  fi

  jq -es 'length == 1 and (.[0] | type == "object")' "$settings_file" >/dev/null 2>&1 \
    || fail "$settings_file is not a valid JSON object. Nothing was changed."
  jq -e '(.hooks == null or (.hooks | type == "object"))
    and (.hooks.SessionStart == null or (.hooks.SessionStart | type == "array"))' \
    "$settings_file" >/dev/null 2>&1 \
    || fail "$settings_file has unexpected hooks. Nothing was changed."
  if is_statusline_configured; then return; fi
  jq -e '.statusLine == null' "$settings_file" >/dev/null \
    || fail "$settings_file already has a different statusLine. Nothing was changed. Remove it, then rerun."
}

# Writes the statusLine and the SessionStart hook in one pass, so there is at most one
# backup per run (two in the same second would collide).
configure_settings() {
  local backup_file updated_settings settings="{}" should_set_statusline=false should_add_hook=false

  if ! is_statusline_configured; then should_set_statusline=true; fi
  if needs_session_start_hook; then should_add_hook=true; fi

  if [[ "$should_set_statusline" == true || "$should_add_hook" == true ]]; then
    if [[ -e "$settings_file" ]]; then
      backup_file="$settings_file.backup-$(date +%Y%m%d%H%M%S)"
      [[ ! -e "$backup_file" ]] || fail "$backup_file already exists"
      cp -p "$settings_file" "$backup_file"
      printf 'BACKUP   %s\n' "$backup_file"
      settings="$(cat "$settings_file")"
    fi

    # Built in full first, so a jq failure cannot truncate the settings file.
    updated_settings="$(printf '%s' "$settings" | jq \
      --argjson should_set_statusline "$should_set_statusline" \
      --argjson should_add_hook "$should_add_hook" \
      --arg statusline_command "$(quoted_command "$statusline_script")" \
      --arg hook_command "$(quoted_command "$session_start_hook_script")" \
      --arg hook_matcher "$session_start_hook_matcher" \
      --argjson hook_timeout "$session_start_hook_timeout" '
        def is_our_hook: type == "object" and .command == $hook_command;
        if $should_set_statusline then .statusLine = {type: "command", command: $statusline_command} else . end
        | if ($should_add_hook | not) then .
          # An entry from an older install: bring it up to date in place, not a duplicate.
          elif any(.hooks.SessionStart[]? | objects | .hooks[]?; is_our_hook) then
            .hooks.SessionStart |= map(
              if type == "object" and (.hooks | type) == "array"
              then .hooks |= map(if is_our_hook then .timeout = $hook_timeout else . end)
              else . end)
          else
            .hooks.SessionStart += [{matcher: $hook_matcher,
              hooks: [{type: "command", command: $hook_command, timeout: $hook_timeout}]}]
          end')"
    printf '%s\n' "$updated_settings" >"$settings_file"
  fi

  if [[ "$should_set_statusline" == true ]]; then
    printf 'SET      %s (statusLine)\n' "$settings_file"
  else
    printf 'OK       %s (statusLine)\n' "$settings_file"
  fi
  if ! has_session_start_hook_script; then
    printf 'SKIPPED  %s (missing or not executable)\n' "$session_start_hook_script"
  elif [[ "$should_add_hook" == true ]]; then
    printf 'SET      %s (SessionStart hook)\n' "$settings_file"
  else
    printf 'OK       %s (SessionStart hook)\n' "$settings_file"
  fi
}

is_macos() {
  [[ "$(uname -s)" == Darwin ]]
}

check_font() {
  if ! is_macos || [[ -e "$font_file" ]]; then return; fi
  command -v brew >/dev/null || fail "Homebrew is required to install $font_cask. Nothing was changed."
}

install_font() {
  if ! is_macos; then
    printf 'SKIPPED  %s (macOS only)\n' "$font_cask"
    return
  fi
  if [[ -e "$font_file" ]]; then
    printf 'OK       %s\n' "$font_file"
    return
  fi
  brew install --cask "$font_cask" || fail "Could not install $font_cask. Everything else is installed; rerun to retry."
  [[ -e "$font_file" ]] || fail "$font_cask was installed, but $font_file is missing"
  printf 'FONT     %s\n' "$font_file"
}

create_links() {
  local index

  mkdir -p "$skills_target_directory"
  for index in "${!link_targets[@]}"; do
    if is_linked_to "${link_targets[$index]}" "${link_sources[$index]}"; then
      printf 'OK       %s\n' "${link_targets[$index]}"
      continue
    fi
    ln -s "${link_sources[$index]}" "${link_targets[$index]}"
    printf 'LINKED   %s\n' "${link_targets[$index]}"
  done
}

remove_stale_links() {
  local link

  for link in "$skills_target_directory"/*; do
    if [[ ! -L "$link" || -e "$link" ]]; then continue; fi
    # Only links into this repo are ours to remove.
    [[ "$(readlink "$link")" == "$skills_source_directory"/* ]] || continue
    rm "$link"
    printf 'REMOVED  %s\n' "$link"
  done
}

collect_links
check_conflicts
check_settings
check_font
create_links
remove_stale_links
configure_settings
install_font
