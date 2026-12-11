# claude
Various Claude files and skills

## What this repo ships

| Path | Purpose |
|---|---|
| `home/CLAUDE.md` | Global Claude Code instructions, linked to `~/.claude/CLAUDE.md` |
| `skills/` | Skills, each linked to `~/.claude/skills/<name>` |
| `statusline/` | Claude Code statusline, enabled through `~/.claude/settings.json` |
| `install.sh` | Creates the links above, enables the statusline, registers the handoff SessionStart hook, and installs the font on macOS |
| `lint_skills.py` | Validates the skills |
| `requirements-dev.txt` | Python dependencies for the linter |
| `tests/` | Tests for the installer, linter, statusline and handoff script |
| `docs/` | Design specs and implementation plans; not installed |
| `CLAUDE.md` | Instructions for working in this repo; not installed globally |

### Skills

| Skill | Purpose | Triggers |
|---|---|---|
| `plan-architecture` | Plans the structure of new software before any code is written: compares architectures, justifies each pattern, stress-tests the design, and records it as an overview and ADRs in the project's `docs/architecture/` | Automatically for new software or a major subsystem, or with `/plan-architecture` |
| `handoff` | Saves a snapshot of where the current work stands, lists past snapshots, and resumes one in a new session with a drift check; stored per project outside any repo (see [Handoffs](#handoffs)) | Only with `/handoff create`, `/handoff resume`, or `/handoff list` |
| `prepare-commit` | Reviews uncommitted changes, runs the project's checks, groups the work into logical commits, and commits it unless something is blocking; never pushes | Only with `/prepare-commit` |

### Agents

None yet. `install.sh` does not install agents.

## Install

```
./install.sh
```

Requires `jq`, and on macOS, Homebrew if the font is not installed yet. Supports macOS and Linux. Safe to rerun; run it again after adding or removing a skill. Edits to
files that are already linked take effect without rerunning it.

- Existing files, or links that point elsewhere, are reported as conflicts and nothing is changed.
- Dangling links in `~/.claude/skills` that point into this repo's `skills/` are removed.
- A `SessionStart` hook running `skills/handoff/hooks/session-start.sh` is added to
  `~/.claude/settings.json`, beside any hooks already there. It is skipped if the script is missing,
  and unexpected `hooks` contents stop the install before anything is changed. Settings are written
  once per run, with at most one backup.
- The `statusLine` entry in `~/.claude/settings.json` is set to this repo's script. The file is
  backed up before it is changed, and other settings are kept. Invalid JSON or a different
  `statusLine` stops the install before anything is changed.
- On macOS, JetBrains Mono Nerd Font is installed with Homebrew unless it is already in
  `~/Library/Fonts`. Select **JetBrainsMono Nerd Font** in your terminal's settings to use it; the
  statusline works with any font. Other systems skip this step.
- If the repo moves, remove the old links and `statusLine` entry, then rerun the script.

## Statusline

```
◆ Opus 5.5 │ ██████░░░░ 58% left 1M │ $1.23 │ 12m5s │ 5h:30% 7d:12%
main* │ +120/-34 │ claude
```

- **Line 1:** model, context left (a bar that drains from green to yellow at 50%, orange at 30%, and
  red with a warning at 10%, plus a `→ /handoff create` hint at 20% or less) and window size, estimated cost (red at $10), elapsed time, and 5-hour and 7-day rate
  limits used (red at 80%)
- **Line 2:** branch (`*` means uncommitted or untracked changes), lines added and removed,
  folder, and worktree or agent name

Sections without data are hidden. Terminals that do not set `COLORTERM` to `truecolor` or `24bit`
show yellow in place of orange. Requires `jq`; `git` is needed for the branch.

Based on [claude-code-statusline](https://github.com/kcchien/claude-code-statusline) by KC Chien,
under the MIT license in `statusline/LICENSE`.

## Handoffs

```
/handoff create [focus]                          # save a snapshot of the current work
/handoff list                                    # show this project's handoffs, newest first
/handoff resume [timestamp | words from title]   # load the newest, or a chosen one
```

- **Where:** `~/.claude/projects/<project>/handoff/`, next to Claude Code's own transcripts and
  `memory/`. `<project>` is the git repo root (or the current folder outside git) with every
  byte other than an ASCII letter or digit replaced by `-` (so a non-ASCII path can differ from
  Claude Code's own folder name), and every subfolder of a repo shares one handoff folder. Handoffs never land inside a repo.
- **Files:** `handoff-YYYYMMDD-HHMMSS.md`, local time. Frontmatter records the title, status
  (`in-progress`, `blocked` or `done`), creation time, project, branch and commit; the body follows a
  fixed set of sections, with Failed Approaches always present.
- **Finding one:** `resume` matches a timestamp prefix (`20261211`, `20261211-1430`) or every word
  of the query anywhere in the title, in any order, ignoring case.
- **Resume** reports drift since the handoff (new commits, a branch change, rewritten history,
  uncommitted changes), summarizes it, and asks before continuing.
- Handoffs are never edited or deleted by the skill.
- **Reminder at session start:** the SessionStart hook in `skills/handoff/hooks/` runs when a
  session starts fresh, after `/clear`, or after compaction (not on `claude --resume`). If the
  project has handoffs, it shows an on-screen message (`systemMessage`) with how many there are and
  which is newest, and gives Claude the same facts as context (`additionalContext`) with an
  instruction to mention them in its first reply, because Claude Code doesn't reliably display a
  SessionStart `systemMessage` (it showed nothing after `/clear`). It prints nothing otherwise,
  never stops a session from starting, reads only the newest handoff so it stays fast, and has a
  10-second timeout.
- **Reminder to save one:** the statusline shows `→ /handoff create` when 20% or less of the
  context window is left.
- **No permission prompts:** every handoff read and write goes through
  `skills/handoff/scripts/handoff.sh`, which the skill pre-approves along with the read-only git commands it
  uses.
- **Caveat:** Claude Code deletes old transcripts after `cleanupPeriodDays`. Whether that ever
  reaches sibling folders such as `handoff/` is unconfirmed. If handoffs go missing, change
  `handoff_directory` in the script to a folder of its own.

## Add a skill

1. Create `skills/<name>/SKILL.md`. `synced` is a reserved name.
2. Put everything else in the layout folders, creating only the ones the skill needs:
   - `commands/`: subcommand flows
   - `scripts/`: executables
   - `hooks/`: Claude Code hook scripts
   - `templates/`: files the skill fills in

   See [CLAUDE.md](CLAUDE.md#skill-layout) for the rules.
3. Run `./lint_skills.py`.
4. Run `./install.sh`.
5. Add the skill to the [Skills](#skills) section above.

## Lint skills

Requires Python 3.9 or newer and PyYAML:

```
python3 -m pip install -r requirements-dev.txt
./lint_skills.py                  # every skill in skills/
./lint_skills.py skills/<name>    # one skill
./lint_skills.py --strict         # warnings fail too
```

Exits with 0 if the skills pass, 1 if problems are found, and 2 if the linter cannot run.
Skills may link to files in other skills, but not to anything else outside their own folder.
The linter also warns when a skill strays from the layout: a file at the skill root other than
`SKILL.md`, a folder other than `commands/`, `scripts/`, `hooks/` or `templates/`, or a script outside
`scripts/` or `hooks/`.

## Run the tests

```
bash tests/test_install.sh
bash tests/test_statusline.sh
bash tests/test_handoff.sh
bash tests/test_handoff_hooks.sh
python3 tests/test_lint_skills.py
```
