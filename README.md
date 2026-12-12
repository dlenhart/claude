# claude
Various Claude files and skills

## What this repo ships

| Path | Purpose |
|---|---|
| `home/CLAUDE.md` | Global Claude Code instructions, linked to `~/.claude/CLAUDE.md` |
| `skills/` | Skills, each linked to `~/.claude/skills/<name>` |
| `statusline/` | Claude Code statusline, enabled through `~/.claude/settings.json` |
| `install.sh` | Creates the links above, enables the statusline, and installs the font on macOS |
| `lint_skills.py` | Validates the skills |
| `requirements-dev.txt` | Python dependencies for the linter |
| `tests/` | Tests for the installer, linter and statusline |
| `docs/` | Design specs and implementation plans; not installed |
| `CLAUDE.md` | Instructions for working in this repo; not installed globally |

### Skills

| Skill | Purpose | Triggers |
|---|---|---|
| `plan-architecture` | Plans the structure of new software before any code is written: compares architectures, justifies each pattern, stress-tests the design, and records it as an overview and ADRs in the project's `docs/architecture/` | Automatically for new software or a major subsystem, or with `/plan-architecture` |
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
  red with a warning at 10%) and window size, estimated cost (red at $10), elapsed time, and 5-hour and 7-day rate
  limits used (red at 80%)
- **Line 2:** branch (`*` means uncommitted or untracked changes), lines added and removed,
  folder, and worktree or agent name

Sections without data are hidden. Terminals that do not set `COLORTERM` to `truecolor` or `24bit`
show yellow in place of orange. Requires `jq`; `git` is needed for the branch.

Based on [claude-code-statusline](https://github.com/kcchien/claude-code-statusline) by KC Chien,
under the MIT license in `statusline/LICENSE`.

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
python3 tests/test_lint_skills.py
```
