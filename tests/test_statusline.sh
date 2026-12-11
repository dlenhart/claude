#!/usr/bin/env bash
# Feeds sample session JSON to statusline.sh and checks the printed text and colors.

set -euo pipefail

project_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
statusline="$project_directory/statusline/statusline.sh"
test_root="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$test_root"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset COLORTERM

escape=$'\033'
current_test=""
fail() { printf 'FAIL: %s: %s\n' "$current_test" "$1" >&2; exit 1; }
begin() { current_test="$1"; }
end() { printf 'PASS: %s\n' "$current_test"; }
render() {
  raw="$(printf '%s' "$1" | bash "$statusline" 2>"$test_root/stderr")" || fail "exited with an error"
  [[ ! -s "$test_root/stderr" ]] || fail "stderr: $(cat "$test_root/stderr")"
  plain="$(printf '%s' "$raw" | sed "s/${escape}\[[0-9;]*m//g")"
}
assert_plain() { [[ "$plain" == "$1" ]] || fail "expected [$1], got [$plain]"; }
assert_has() { [[ "$plain" == *"$1"* ]] || fail "expected [$1] in [$plain]"; }
assert_lacks() { [[ "$plain" != *"$1"* ]] || fail "unexpected [$1] in [$plain]"; }
assert_raw() { [[ "$raw" == *"$1"* ]] || fail "expected color sequence missing"; }
directory_json() { jq -n --arg directory "$1" '{workspace: {current_dir: $directory}}'; }

begin full_session
mkdir "$test_root/plain"
render "$(jq -n --arg directory "$test_root/plain" '{
  model: {display_name: "Opus"}, workspace: {current_dir: $directory},
  context_window: {used_percentage: 42.9, context_window_size: 1000000},
  cost: {total_cost_usd: 1.234, total_duration_ms: 725000, total_lines_added: 120, total_lines_removed: 34},
  rate_limits: {five_hour: {used_percentage: 30.5}, seven_day: {used_percentage: 12}}}')"
assert_plain "◆ Opus │ ██████░░░░ 58% left 1M │ \$1.23 │ 12m5s │ 5h:30% 7d:12%
+120/-34 │ plain"
end

begin missing_and_null_fields
for json in '{}' '{"model":null,"context_window":{"used_percentage":null},"cost":null}'; do
  render "$json"
  assert_plain "◆ unknown model │ ██████████ 100% left │ \$0.00"
done
end

begin wrong_types
# shellcheck disable=SC2016 # The literal command substitution must not be executed.
render '{"model":{"display_name":7},"cost":{"total_cost_usd":"a[$(touch x)]"},"context_window":{"used_percentage":"50"}}'
assert_plain "◆ unknown model │ ██████████ 100% left │ \$0.00"
end

begin extreme_numbers
render '{"context_window":{"used_percentage":250},"cost":{"total_cost_usd":1e300,"total_duration_ms":-5}}'
assert_has "░░░░░░░░░░ 0% left ⚠"
render '{"cost":{"total_cost_usd":-3}}'
assert_has "\$0.00"
render '{"context_window":{"used_percentage":-20}}'
assert_has "██████████ 100% left"
end

begin invalid_input
for json in '' 'not json' '[]' '"text"'; do
  render "$json"
  assert_plain "statusline: invalid session data"
done
end

begin missing_jq
raw="$(printf '{}' | PATH=/nonexistent "$BASH" "$statusline")"
[[ "$raw" == *"jq not found"* ]] || fail "expected a message"
end

begin context_thresholds
for expectation in 49:51:32 50:50:33 69:31:33 70:30:33 89:11:33 90:10:31 100:0:31; do
  IFS=: read -r used remaining color <<< "$expectation"
  render "{\"context_window\":{\"used_percentage\":$used}}"
  assert_raw "${escape}[${color}m$remaining% left"
done
render '{"context_window":{"used_percentage":90}}'
assert_has "10% left ⚠"
render '{"context_window":{"used_percentage":89}}'
assert_lacks "⚠"
end

begin context_size
render '{"context_window":{"context_window_size":200000}}'
assert_has "left 200k"
render '{"model":{"display_name":"Opus (1M context)"},"context_window":{"context_window_size":1000000}}'
assert_lacks "left 1M"
end

begin cost
for expectation in "0.05:33:\$0.05" "0.999:33:\$1.00" "10:31:\$10.00" "0:90:\$0.00"; do
  IFS=: read -r cost color text <<< "$expectation"
  render "{\"cost\":{\"total_cost_usd\":$cost}}"
  assert_raw "${escape}[${color}m$text"
done
end

begin duration
for expectation in 1000:0m1s 3599000:59m59s 3600000:1h0m 7500000:2h5m; do
  render "{\"cost\":{\"total_duration_ms\":${expectation%:*}}}"
  assert_has " │ ${expectation#*:}"
done
render '{"cost":{"total_duration_ms":999}}'
assert_lacks "0m0s"
end

begin rate_limits
render '{"rate_limits":{"five_hour":{"used_percentage":0}}}'
assert_has "5h:0%"
assert_lacks "7d:"
render '{"rate_limits":{"five_hour":{"used_percentage":79},"seven_day":{"used_percentage":80}}}'
assert_raw "${escape}[90m5h:79%"
assert_raw "${escape}[31m7d:80%"
end

begin worktree_and_agent
render '{"agent":{"name":"reviewer"}}'
assert_has "⚙ reviewer"
render '{"agent":{"name":"reviewer"},"worktree":{"name":"feature"}}'
assert_has "⚙ worktree:feature"
assert_lacks "reviewer"
end

begin truecolor
for expectation in 69:31:33 70:30:"38;2;255;140;0" 89:11:"38;2;255;140;0" 90:10:31; do
  IFS=: read -r used remaining color <<< "$expectation"
  raw="$(printf '{"context_window":{"used_percentage":%s}}' "$used" | COLORTERM=truecolor bash "$statusline")"
  assert_raw "${escape}[${color}m$remaining% left"
  assert_raw "${escape}[${color}m█"
  assert_raw "█${escape}[90m░"
done
end

begin git_states
repository="$test_root/repo"
git init -q "$repository"
git -C "$repository" checkout -q -b first
render "$(directory_json "$repository")"
assert_has "first │ repo"
commit() { git -C "$repository" -c user.name=t -c user.email=t@example.com commit -qm "$1"; }
echo a >"$repository/a"
render "$(directory_json "$repository")"
assert_has "first* │ repo"
git -C "$repository" add a
render "$(directory_json "$repository")"
assert_has "first*"
commit initial
render "$(directory_json "$repository")"
assert_has "first │"
echo b >"$repository/a"
render "$(directory_json "$repository")"
assert_has "first*"
git -C "$repository" checkout -q -- a
git -C "$repository" checkout -q --detach
render "$(directory_json "$repository")"
assert_has "$(git -C "$repository" rev-parse HEAD | cut -c1-7) │"
end

begin repositories_do_not_share_state
git -C "$repository" checkout -q first
git init -q "$test_root/other"
git -C "$test_root/other" checkout -q -b second
render "$(directory_json "$repository")"
assert_has "first"
render "$(directory_json "$test_root/other")"
assert_has "second"
end

begin fsmonitor_hook_does_not_run
printf '#!/bin/sh\ntouch "%s/hook_ran"\n' "$test_root" >"$test_root/hook"
chmod +x "$test_root/hook"
git -C "$repository" config core.fsmonitor "$test_root/hook"
render "$(directory_json "$repository")"
[[ ! -e "$test_root/hook_ran" ]] || fail "hook ran"
end

begin odd_names
odd_directory="$test_root/my \\033[31m %s \$(x) dir"
mkdir "$odd_directory"
render "$(directory_json "$odd_directory")"
assert_has "my \\033[31m %s \$(x) dir"
render '{"model":{"display_name":"a\u001b[31m\nb\u009bc"}}'
assert_plain "◆ a[31mbc │ ██████████ 100% left │ \$0.00"
render "$(directory_json /)"
assert_has "/"
end

begin bar_rounds_up
for expectation in "0:██████████" "1:██████████" "10:█████████░" "12:█████████░" "90:█░░░░░░░░░" "99:█░░░░░░░░░" "100:░░░░░░░░░░"; do
  render "{\"context_window\":{\"used_percentage\":${expectation%:*}}}"
  assert_has "│ ${expectation#*:} "
done
end

context_json() { jq -n --argjson used "$1" '{context_window: {used_percentage: $used}}'; }

begin handoff_hint_absent_above_threshold
render "$(context_json 79)"
assert_has "21% left"
assert_lacks "/handoff create"
end

begin handoff_hint_at_threshold
render "$(context_json 80)"
assert_has "20% left → /handoff create"
end

begin handoff_hint_with_warning
render "$(context_json 95)"
assert_has "5% left ⚠ → /handoff create"
end

begin handoff_hint_at_zero
render "$(context_json 100)"
assert_has "0% left ⚠ → /handoff create"
end
