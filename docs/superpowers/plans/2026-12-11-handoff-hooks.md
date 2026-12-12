# Handoff Reminders Implementation Plan

> **Historical (2026-12-12):** The handoff skill was removed from this repo and rebuilt as the separate Redrover plugin. Kept for history; nothing described here ships from this repo anymore.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (chosen for the previous plan) to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A SessionStart hook that mentions saved handoffs, registered by `install.sh`, and a statusline hint to run `/handoff create` when the context window is low.

**Architecture:** The hook script lives in `skills/handoff/hooks/` and reuses `handoff.sh list`. `install.sh` writes `statusLine` and the hook entry into settings in one pass, with one backup. The statusline hint is self-contained in `statusline/statusline.sh`.

**Tech Stack:** Bash 3.2, `jq` (already required by `install.sh` and the statusline).

**Spec:** `docs/superpowers/specs/2026-12-11-handoff-hooks-design.md`

## Global Constraints

- **User CLAUDE.md:** tests after implementation; **no commits**.
- **Bash 3.2 compatible; macOS and Linux.**
- **Hook never fails a session:** every path exits `0`, and on error prints nothing to stdout.
- **Matcher:** exactly `startup|clear|compact`. **Hint threshold:** `20` (remaining percent, inclusive).
- **Hint text:** exactly `→ /handoff create`.
- **Never mention** the reference project's URL or author.
- **README** updated in the same change.

## Review Focus

1. **Hook run from a subfolder of a repo** (`cwd` = `repo/src`): it still finds the repo's handoffs, because `handoff.sh` resolves the git root. *Test in Task 1.*
2. **Settings already holding other SessionStart hooks or other hook events:** all kept, ours appended. *Test in Task 2.*
3. **Settings where our hook is present but `statusLine` is not (or the reverse):** only the missing part is added, with one backup. *Test in Task 2.*
4. **Repo path with a single quote or spaces:** the registered hook command still runs. *Test in Task 2, alongside the existing statusline quoting.*
5. **Context exactly at 20% and at 0%:** hint shown at both, with `⚠` at 0%. *Test in Task 3.*

---

### Task 1: SessionStart hook script

**Files:**
- Create: `skills/handoff/hooks/session-start.sh` (mode 100755)
- Test: `tests/test_handoff_hooks.sh`

**Interfaces:**
- Consumes: `handoff.sh list`. Output is `no handoffs for <project>`, or a header row plus one row per valid handoff, newest first. Exit `0`.
- Produces: an executable that reads SessionStart JSON on stdin (it uses `.cwd`) and prints the two-line reminder from the spec, or nothing. Exit `0` always.

- [ ] **Step 1: Implement**

1. Locate `handoff.sh` as `"$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/scripts/handoff.sh"`.
2. Read `cwd` with `jq -r '.cwd // empty'`, discarding errors. If it's empty or `cd` fails, exit `0`.
3. Run `list`. Exit `0` on failure or a `no handoffs for` result.
4. Count = lines − 1. Newest = line 2.
5. Print:
   - Line 1: `This project has <N> saved handoff(s). Newest: <row>`
   - Line 2: `Mention this to the user in one line at the start of your first reply: they can run /handoff resume to load it or /handoff list to see all.`
6. Do not use `set -e`, because no failure may surface. Use `set -u` and explicit checks.

- [ ] **Step 2: Write `tests/test_handoff_hooks.sh`**

Use the same harness style as `tests/test_handoff.sh`: a temporary `HOME`, `GIT_CONFIG_GLOBAL=/dev/null`, `make_repo`, and saving through `handoff.sh save` with `HANDOFF_TIMESTAMP`. Feed the hook JSON with `jq -n --arg cwd … '{cwd: $cwd, source: "startup"}'`.

- `no_handoffs_prints_nothing` → empty stdout, exit `0`.
- `reports_count_and_newest`: two handoffs, the newer titled `Newer work` → stdout line 1 starts with `This project has 2 saved handoff(s). Newest: 20261211-` and contains `Newer work`, and line 2 contains `/handoff resume`.
- `subfolder_cwd_finds_repo_handoffs`: `cwd` = `repo/src` → same output as for the root.
- `non_git_folder_works`: a handoff saved in a plain folder → reported.
- `bad_input_is_silent`: stdin `not json`, `{}`, and `{"cwd":"/does/not/exist"}` → each gives empty stdout and exit `0`.

- [ ] **Step 3: Run**

Run `bash tests/test_handoff_hooks.sh && ./lint_skills.py --strict skills/handoff`. Expected: all `PASS`, and the linter reports no problems.

---

### Task 2: Register the hook in `install.sh`

**Files:**
- Modify: `install.sh`: `check_settings` and `configure_statusline` (lines ~85–128), and the call list at the bottom.
- Test: `tests/test_install.sh` (append)

**Interfaces:**
- Consumes: the path `skills/handoff/hooks/session-start.sh` from Task 1.
- Produces: settings containing `hooks.SessionStart[] = {matcher: "startup|clear|compact", hooks: [{type: "command", command: <quoted repo path>}]}`.

- [ ] **Step 1: Implement**

- Add `session_start_hook_script="$repository_directory/skills/handoff/hooks/session-start.sh"`.
- Generalize `statusline_command` into `quoted_command <path>`, keeping the existing quoting.
- Add:
  - `is_session_start_hook_configured`: jq `any(.hooks.SessionStart[]?.hooks[]?; .type == "command" and .command == $command)`.
  - `has_session_start_hook_script`: `-x` on the script.
- Rename `configure_statusline` to `configure_settings`. It backs up once and applies a single jq program that:
  - sets `.statusLine` when it's not configured;
  - appends the SessionStart entry when the script exists and the hook isn't configured.

  If neither changes, print `OK … (statusLine)` and `OK … (SessionStart hook)` and write nothing.
- Status lines:
  - `SET      <settings> (statusLine)` / `OK …` as today;
  - `SET      <settings> (SessionStart hook)` / `OK      …` / `SKIPPED  <script> (missing)`.
- `check_settings`: add a check that `.hooks`, if present, is an object, and `.hooks.SessionStart`, if present, is an array. Otherwise fail `… has unexpected hooks. Nothing was changed.`
- Write the settings with the existing method: built in full, then `printf` to the path, which keeps symlinks.

- [ ] **Step 2: Append tests**

In the throwaway repo, `mkdir -p skills/handoff/hooks` and copy the real hook script for tests that need it (a `with_hook_script` helper). Existing tests stay as they are. The repo copy without the script exercises SKIPPED.

- `hook_registered_on_fresh_install` → one SessionStart entry with matcher `startup|clear|compact`, and its command equals the quoted script path.
- `hook_skipped_without_script` → no `.hooks`, and the output has `SKIPPED`.
- `hook_rerun_changes_nothing` → second run: settings byte-identical, backup count unchanged.
- `other_hooks_are_kept`: start with `{"hooks":{"SessionStart":[{"matcher":"startup","hooks":[{"type":"command","command":"echo hi"}]}],"Stop":[{"hooks":[{"type":"command","command":"true"}]}]}}` → both are kept, ours appended, two SessionStart entries.
- `one_backup_for_both_changes`: start with `{"theme":"dark"}` → exactly one backup, and both `statusLine` and the hook are present.
- `only_missing_part_added`: statusLine already configured, hook missing → hook added, `statusLine` unchanged, one backup.
- `registered_hook_command_runs`: run `sh -c "<command>"` with `{"cwd":"<dir without handoffs>"}` on stdin → exit `0`, empty output. Run it from a repo copy whose path contains a space and a `'`, following the existing statusline-quoting test pattern.
- `unexpected_hooks_shape_changes_nothing`: `{"hooks":[]}` and `{"hooks":{"SessionStart":{}}}` → install fails, settings unchanged.

- [ ] **Step 3: Run**

Run `bash tests/test_install.sh`. Expected: all pass, including the existing tests.

---

### Task 3: Statusline hint

**Files:**
- Modify: `statusline/statusline.sh`: constants near line 15, `render_context` near line 113
- Test: `tests/test_statusline.sh` (append; update any exact-line assertions that now include the hint)

**Interfaces:**
- Produces: context section text `… N% left[ ⚠][ → /handoff create] …`.

- [ ] **Step 1: Implement**

- Add `HANDOFF_HINT_THRESHOLD=20`.
- In `render_context`, after the `⚠` line: if `remaining <= HANDOFF_HINT_THRESHOLD`, print `' %s→ /handoff create%s' "$color" "$RESET"`.

- [ ] **Step 2: Append tests**

- `handoff_hint_absent_above_threshold`: `used_percentage: 79` → contains `21% left` and lacks `/handoff create`.
- `handoff_hint_at_threshold`: `used_percentage: 80` → contains `20% left → /handoff create`.
- `handoff_hint_with_warning`: `used_percentage: 95` → contains `5% left ⚠ → /handoff create`.
- `handoff_hint_at_zero`: `used_percentage: 100` → contains `0% left ⚠ → /handoff create`.

Then update any existing assertion broken by the hint (the `0% left ⚠` and `10% left ⚠` cases use `assert_has`, so they should still pass; verify).

- [ ] **Step 3: Run**

Run `bash tests/test_statusline.sh`. Expected: all `PASS`.

---

### Task 4: README and full verification

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Update the README**

- **Handoffs section:** a bullet on the SessionStart reminder (when it fires, what it prints, that it never blocks a session) and on the statusline hint.
- **Install notes:** a bullet saying `install.sh` adds the SessionStart hook to `~/.claude/settings.json` with the same backup and keep-other-settings guarantees, and skips it if the script is missing.
- **Statusline section:** mention the `→ /handoff create` hint at 20% or less left.
- **Run the tests:** add `bash tests/test_handoff_hooks.sh`.
- **"What this repo ships":** the `install.sh` row mentions the hook.

- [ ] **Step 2: Full suite**

Run `bash tests/test_install.sh && bash tests/test_statusline.sh && bash tests/test_handoff.sh && bash tests/test_handoff_hooks.sh && python3 tests/test_lint_skills.py && ./lint_skills.py --strict`. Expected: all pass.

- [ ] **Step 3: Install**

Run `./install.sh`. Expected: `BACKUP …`, `SET … (SessionStart hook)`, and `OK … (statusLine)`. Then run `jq '.hooks.SessionStart' ~/.claude/settings.json` to show the entry.

- [ ] **Step 4: Stop for the user's manual check.** Do not commit.
