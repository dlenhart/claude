# Handoff Reminders: Design

> **Historical (2026-12-12):** The handoff skill was removed from this repo and rebuilt as the separate Redrover plugin. Kept for history; nothing described here ships from this repo anymore.

Date: 2026-12-11
Status: Approved 2026-12-11 (ideas 1–3 approved by the user; low-context hint goes in the statusline)

## Intent

The `/handoff` skill only helps if handoffs are actually created and picked up. Add two light
reminders: tell a new session that a handoff exists, and suggest creating one when the context
window is nearly full.

## Goals, non-goals, anti-goals

- Goal: a session that starts fresh, after `/clear`, or after compaction learns that this project
  has handoffs, and tells the user in one line.
- Goal: the statusline suggests `/handoff create` when 20% or less of the context window is left.
- Non-goal: loading or summarizing a handoff automatically. Resume stays explicit, because it checks
  drift and asks first.
- Non-goal: writing handoffs from a hook. Hooks run shell commands and cannot synthesize the
  conversation.
- Anti-goal: a reminder that breaks or delays session start, or that adds noise to projects with no
  handoffs.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| SessionStart hook that prints the newest handoff's `list` row | Small; reuses `handoff.sh list`; one line of context | **Chosen** for 1 and 2 |
| Hook that loads the whole handoff | Stale or off-topic context with no drift check | Rejected |
| PreCompact or Stop hook for the low-context nudge | PreCompact fires too late; Stop would need to parse the transcript | Rejected |
| Low-context hint in `statusline/statusline.sh` | No hook needed; the statusline already knows context left | **Chosen** for 3 (user decision) |
| Statusline calls a script inside the skill for the hint | Keeps everything in the skill folder, but couples the statusline to the skill | Rejected by the user |

## Design

### `skills/handoff/hooks/session-start.sh` (user: hooks in their own folder in the skill)

- Registered for SessionStart sources `startup`, `clear` and `compact`, but not `resume`, since a
  resumed session already has its transcript.
- Reads the hook's stdin JSON, changes to its `cwd`, and runs `../scripts/handoff.sh list`.
- With no handoffs, or on any error, it prints nothing and exits 0. A reminder must never stop a
  session from starting.
- Otherwise it prints, to stdout (Claude Code adds SessionStart stdout to the session's context):

  ```
  This project has <N> saved handoff(s). Newest: <the newest row from handoff.sh list>
  Mention this to the user in one line at the start of your first reply: they can run
  /handoff resume to load it or /handoff list to see all.
  ```

### Registration in `install.sh`

- Adds to `~/.claude/settings.json` one `hooks.SessionStart` entry with matcher
  `startup|clear|compact`, running the hook script by its repo path, shell-quoted the same way as
  `statusLine`.
- The existing guarantees still hold: back up once, stop on invalid JSON before changing anything,
  keep every other setting and hook, report `OK` if the entry is already present (matched on the
  command), and leave a symlinked settings file a symlink.
- Settings are written once per run, with a single backup, whether the statusline, the hook or both
  change. This needs a small refactor of `configure_statusline`, because two backups in the same
  second would collide.
- If the hook script is missing from the repo, registration is skipped and reported (`SKIPPED`), so
  the installer still works on a checkout without the skill.

### Statusline hint

- In `render_context`: when the remaining percentage is 20 or less, append ` → /handoff create` in
  the same color as the remaining percentage, after the existing `⚠` at 10% or less.
- The threshold is a named constant. The statusline does not check whether the skill is installed;
  both ship from this repo.

### Tests and docs

- New `tests/test_handoff_hooks.sh`: no handoffs prints nothing; handoffs print the count and newest
  row; a non-git folder works; bad or missing JSON, or a missing `cwd`, prints nothing and exits 0.
- `tests/test_install.sh`: hook registered on a fresh install; rerun changes nothing; existing
  SessionStart hooks kept; exactly one backup when both settings change; the registered command
  runs; skipped when the script is absent.
- `tests/test_statusline.sh`: hint absent at 21%, present at 20% and 5% (with `⚠` at 5%).
- README: the hook in the Handoffs section and in the install notes; the hint in the Statusline
  section; the new test command.

## Open for manual check

- That the `startup|clear|compact` matcher selects those three sources. Matchers are regexes for
  tool events; for SessionStart this is assumed, not confirmed.
- That Claude mentions the reminder in its first reply.
