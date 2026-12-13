#!/usr/bin/env bash
# Runs install.sh from a throwaway repo copy against a throwaway HOME.

set -euo pipefail

project_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
test_root="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$test_root"' EXIT

fail() { printf 'FAIL: %s: %s\n' "$current_test" "$1" >&2; exit 1; }
assert_link() { [[ -L "$1" && "$(readlink "$1")" == "$2" ]] || fail "$1 should link to $2"; }
assert_absent() { [[ ! -e "$1" && ! -L "$1" ]] || fail "$1 should not exist"; }

# Stubbed for every test, so no test can install anything for real.
stubs="$test_root/stubs"
mkdir "$stubs"
cat >"$stubs/uname" <<'STUB'
#!/bin/sh
echo "${FAKE_SYSTEM:-Darwin}"
STUB
cat >"$stubs/brew" <<'STUB'
#!/bin/sh
echo "$*" >>"$HOME/brew_calls"
[ -z "${FAKE_BREW_FAILS:-}" ] || exit 1
[ -z "${FAKE_BREW_INSTALLS_NOTHING:-}" ] || exit 0
mkdir -p "$HOME/Library/Fonts"
touch "$HOME/Library/Fonts/JetBrainsMonoNerdFont-Regular.ttf"
STUB
chmod +x "$stubs/uname" "$stubs/brew"
export PATH="$stubs:$PATH"

run_install() { HOME="$home" bash "$repository/install.sh" >"$test_root/output" 2>&1; }
assert_succeeds() { run_install || { cat "$test_root/output"; fail "install should succeed"; }; }
assert_fails() { ! run_install || fail "install should fail"; }

begin() {
  current_test="$1"
  # Spaces in the paths exercise quoting.
  repository="$test_root/$1/my repo"
  home="$test_root/$1/my home"
  mkdir -p "$repository/home" "$repository/statusline" "$repository/skills/alpha" "$repository/agents" "$home"
  cp "$project_directory/install.sh" "$repository/"
  settings="$home/.claude/settings.json"
  cp "$project_directory/statusline/statusline.sh" "$repository/statusline/"
  echo rules >"$repository/home/CLAUDE.md"
  echo skill >"$repository/skills/alpha/SKILL.md"
  echo agent >"$repository/agents/reviewer.md"
}
end() { printf 'PASS: %s\n' "$current_test"; }

begin fresh_install
assert_succeeds
assert_link "$home/.claude/CLAUDE.md" "$repository/home/CLAUDE.md"
assert_link "$home/.claude/skills/alpha" "$repository/skills/alpha"
assert_link "$home/.claude/agents/reviewer.md" "$repository/agents/reviewer.md"
end

begin only_markdown_files_are_agents
echo license >"$repository/agents/LICENSE"
assert_succeeds
assert_absent "$home/.claude/agents/LICENSE"
end

begin missing_agents_directory_is_allowed
rm -r "$repository/agents"
assert_succeeds
assert_link "$home/.claude/skills/alpha" "$repository/skills/alpha"
assert_absent "$home/.claude/agents"
end

begin agent_conflict_changes_nothing
mkdir -p "$home/.claude/agents"
echo mine >"$home/.claude/agents/reviewer.md"
assert_fails
[[ "$(cat "$home/.claude/agents/reviewer.md")" == mine ]] || fail "existing agent was altered"
assert_absent "$home/.claude/CLAUDE.md"
end

begin only_own_stale_agent_links_are_removed
assert_succeeds
echo private >"$home/.claude/agents/private.md"
ln -s /elsewhere "$home/.claude/agents/foreign.md"
rm "$repository/agents/reviewer.md"
assert_succeeds
assert_absent "$home/.claude/agents/reviewer.md"
assert_link "$home/.claude/agents/foreign.md" /elsewhere
[[ -f "$home/.claude/agents/private.md" ]] || fail "private agent was removed"
end

begin linked_agents_directory_is_rejected
mkdir "$home/.claude" "$home/elsewhere"
ln -s "$home/elsewhere" "$home/.claude/agents"
assert_fails
assert_absent "$home/elsewhere/reviewer.md"
assert_absent "$home/.claude/CLAUDE.md"
end

begin rerun_creates_no_nested_links
assert_succeeds
assert_succeeds
assert_absent "$repository/skills/alpha/alpha"
end

begin empty_skills_directory
rm -r "$repository/skills/alpha"
assert_succeeds
assert_link "$home/.claude/CLAUDE.md" "$repository/home/CLAUDE.md"
end

begin file_conflict_changes_nothing
mkdir "$home/.claude"
echo mine >"$home/.claude/CLAUDE.md"
assert_fails
[[ "$(cat "$home/.claude/CLAUDE.md")" == mine ]] || fail "existing file was altered"
assert_absent "$home/.claude/skills"
end

begin foreign_link_conflict_changes_nothing
mkdir -p "$home/.claude/skills"
ln -s /elsewhere "$home/.claude/skills/alpha"
assert_fails
assert_link "$home/.claude/skills/alpha" /elsewhere
assert_absent "$home/.claude/CLAUDE.md"
end

begin only_own_stale_links_are_removed
assert_succeeds
mkdir "$home/.claude/skills/private"
ln -s /elsewhere "$home/.claude/skills/foreign"
rm -r "$repository/skills/alpha"
assert_succeeds
assert_absent "$home/.claude/skills/alpha"
assert_link "$home/.claude/skills/foreign" /elsewhere
[[ -d "$home/.claude/skills/private" ]] || fail "private skill was removed"
end

begin missing_skill_file_changes_nothing
mkdir "$repository/skills/beta"
assert_fails
assert_absent "$home/.claude"
end

begin reserved_name_is_rejected
mkdir "$repository/skills/synced"
echo skill >"$repository/skills/synced/SKILL.md"
assert_fails
assert_absent "$home/.claude"
end

begin linked_skills_directory_is_rejected
mkdir "$home/.claude" "$home/elsewhere"
ln -s "$home/elsewhere" "$home/.claude/skills"
assert_fails
assert_absent "$home/elsewhere/alpha"
end

count_backups() { find "$home/.claude" -name 'settings.json.backup-*' | wc -l | tr -d ' '; }

begin settings_are_created
assert_succeeds
[[ "$(jq -r '.statusLine.type' "$settings")" == command ]] || fail "wrong type"
[[ "$(count_backups)" == 0 ]] || fail "unexpected backup"
end

begin configured_command_runs
repository="$test_root/$current_test/it's a repo"
mv "$test_root/$current_test/my repo" "$repository"
assert_succeeds
output="$(echo '{}' | sh -c "$(jq -r '.statusLine.command' "$settings")")" || fail "command does not run"
[[ "$output" == *"unknown model"* ]] || fail "unexpected output: $output"
end

begin other_settings_are_kept_and_backed_up
mkdir "$home/.claude"
echo '{"theme":"dark","nested":{"a":[1,2]}}' >"$settings"
chmod 600 "$settings"
cp "$settings" "$test_root/original"
assert_succeeds
[[ "$(jq -cS 'del(.statusLine)' "$settings")" == "$(jq -cS . "$test_root/original")" ]] || fail "other settings changed"
cmp -s "$settings".backup-* "$test_root/original" || fail "backup differs"
[[ "$(find "$settings" -perm 600)" ]] || fail "permissions changed"
end

begin settings_rerun_changes_nothing
mkdir "$home/.claude"
echo '{}' >"$settings"
assert_succeeds
cp "$settings" "$test_root/original"
assert_succeeds
cmp -s "$settings" "$test_root/original" || fail "settings changed"
[[ "$(count_backups)" == 1 ]] || fail "expected one backup"
end

begin extra_statusline_options_are_kept
assert_succeeds
jq '.statusLine.padding = 2' "$settings" >"$test_root/padded"
cp "$test_root/padded" "$settings"
assert_succeeds
cmp -s "$settings" "$test_root/padded" || fail "settings changed"
end

begin symlinked_settings_stay_symlinked
mkdir "$home/.claude"
echo '{}' >"$home/dotfile"
ln -s "$home/dotfile" "$settings"
assert_succeeds
assert_link "$settings" "$home/dotfile"
jq -e .statusLine "$home/dotfile" >/dev/null || fail "statusLine was not set"
end

for contents in '' 'not json' '[]' '{} {}' '{"statusLine":{"type":"command","command":"other"}}' '{"statusLine":false}'; do
  begin "unusable_settings_change_nothing_$(printf '%s' "$contents" | cksum | cut -d' ' -f1)"
  mkdir "$home/.claude"
  printf '%s' "$contents" >"$settings"
  assert_fails
  [[ "$(cat "$settings")" == "$contents" ]] || fail "settings changed"
  assert_absent "$home/.claude/CLAUDE.md"
  end
done

begin missing_jq_changes_nothing
mkdir "$test_root/bin"
for tool in bash dirname basename readlink sed; do
  ln -s "$(command -v "$tool")" "$test_root/bin/$tool"
done
! PATH="$test_root/bin" run_install || fail "install should fail"
grep -q 'jq is required' "$test_root/output" || fail "expected a jq message"
assert_absent "$home/.claude"
end

begin font_is_installed_once
assert_succeeds
assert_succeeds
[[ "$(cat "$home/brew_calls")" == "install --cask font-jetbrains-mono-nerd-font" ]] || fail "expected one brew call"
end

begin existing_font_needs_no_homebrew
mkdir -p "$home/Library/Fonts"
touch "$home/Library/Fonts/JetBrainsMonoNerdFont-Regular.ttf"
assert_succeeds
assert_absent "$home/brew_calls"
end

begin font_is_skipped_off_macos
FAKE_SYSTEM=Linux assert_succeeds
assert_absent "$home/brew_calls"
assert_link "$home/.claude/CLAUDE.md" "$repository/home/CLAUDE.md"
end

begin font_failure_is_reported_and_retried
export FAKE_BREW_FAILS=1
assert_fails
unset FAKE_BREW_FAILS
grep -q 'rerun to retry' "$test_root/output" || fail "expected a retry message"
assert_link "$home/.claude/CLAUDE.md" "$repository/home/CLAUDE.md"
assert_succeeds
[[ -e "$home/Library/Fonts/JetBrainsMonoNerdFont-Regular.ttf" ]] || fail "font was not installed"
end

begin font_missing_after_install_is_reported
export FAKE_BREW_INSTALLS_NOTHING=1
assert_fails
unset FAKE_BREW_INSTALLS_NOTHING
end

begin missing_homebrew_changes_nothing
ln -s "$(command -v jq)" "$test_root/bin/jq"
ln -s "$stubs/uname" "$test_root/bin/uname"
! PATH="$test_root/bin" run_install || fail "install should fail"
grep -q 'Homebrew is required' "$test_root/output" || fail "expected a Homebrew message"
assert_absent "$home/.claude"
end
