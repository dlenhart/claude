#!/usr/bin/env bash
# SessionStart hook: tells a new session that this project has saved handoffs.
# It prints one JSON object: systemMessage for the screen and additionalContext for Claude.
# Claude Code doesn't reliably display a SessionStart systemMessage (nothing showed after
# /clear), so additionalContext tells Claude to pass the reminder on in its first reply.
# A reminder must never stop a session from starting, so every path exits 0 and errors
# print nothing.

set -u

handoff_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/scripts/handoff.sh"

session_directory=$(jq -r '.cwd // empty' 2>/dev/null) || exit 0
[[ -n "$session_directory" ]] || exit 0
cd "$session_directory" 2>/dev/null || exit 0

summary=$("$handoff_script" summary 2>/dev/null) || exit 0
IFS=$'\t' read -r handoff_count newest_timestamp newest_status newest_title <<<"$summary" || exit 0
[[ -n "$newest_title" ]] || exit 0

reminder=$(printf 'This project has %s saved handoff(s). Newest: %s (%s, %s)' \
  "$handoff_count" "$newest_title" "$newest_timestamp" "$newest_status")

# jq escapes titles containing quotes or backslashes; stdout must be nothing but this object.
jq -cn --arg reminder "$reminder" '{
  systemMessage: ($reminder + ". Run /handoff resume to load it or /handoff list to see all."),
  hookSpecificOutput: {
    hookEventName: "SessionStart",
    additionalContext: ($reminder + ". The user may not have seen this on screen. Mention it once at the start of your first reply, with the suggestion to run /handoff resume to load it or /handoff list to see all.")
  }
}' 2>/dev/null || exit 0
exit 0
