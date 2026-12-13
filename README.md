# claude
Claude Code configuration: global instructions, skills, subagents, and a statusline, with the
tooling to install, lint, and test them.

## What this repo ships

| Path | Purpose |
|---|---|
| `home/CLAUDE.md` | Global Claude Code instructions, linked to `~/.claude/CLAUDE.md` |
| `skills/` | Skills, each linked to `~/.claude/skills/<name>` |
| `agents/` | Subagents, each linked to `~/.claude/agents/<name>.md` |
| `statusline/` | Claude Code statusline, enabled through `~/.claude/settings.json` |
| `install.sh` | Creates the links above, enables the statusline, and installs the font on macOS |
| `lint_skills.py` | Validates the skills and agents, and the references between them |
| `requirements-dev.txt` | Python dependencies for the linter |
| `tests/` | Tests for the installer, linter and statusline, and `run_all.sh` to run everything |
| `CLAUDE.md` | Instructions for working in this repo; not installed globally |

### Skills

| Skill | Purpose | Triggers |
|---|---|---|
| `plan-architecture` | Plans the structure of new software before any code is written: compares architectures, justifies each pattern, stress-tests the design, and records it as an overview and ADRs in the project's `docs/architecture/` | Automatically for new software or a major subsystem, or with `/plan-architecture` |
| `prepare-commit` | Reviews uncommitted changes through the `diff-reviewer` and `docs-drift-checker` agents plus its own mechanical checks, runs the project's checks, groups the work into logical commits, and commits it unless something is blocking; never pushes. A WILL BREAK finding or documentation drift that a CLAUDE.md rule requires fixing blocks the commit | Only with `/prepare-commit` |
| `review-architecture` | Sends existing code to the `architecture-reviewer` agent and reports its findings, ranked must, should, and could, with a recommendation of where to start; never edits code | Only with `/review-architecture [path ...] [focus]` |

### Agents

Subagents run in their own context with only the tools and model their frontmatter names. You do
not invoke them directly: a skill dispatches each one, and an agent you want to start by hand gets a
thin skill in front of it.

| Agent | Tools | Model | Purpose | Dispatched by |
|---|---|---|---|---|
| `diff-reviewer` | Read, Grep, Glob | opus | Reviews a diff, tries to disprove each suspicion, and returns findings tiered WILL BREAK, WILL COST, WILL ROT, and NIT, with a `SHIP` / `SHIP WITH FIXES` / `DO NOT SHIP` verdict | `prepare-commit` |
| `docs-drift-checker` | Read, Grep, Glob | sonnet | Reports documentation the diff left stale, missing, or wrong, and the CLAUDE.md rule that requires it, if any; never edits or invents commands | `prepare-commit` |
| `architecture-reviewer` | Read, Grep, Glob | opus | Inventories every unit in scope, maps responsibilities and dependencies, and reports layering, boundary, and pattern findings checked on disk | `review-architecture` |

The agents' review techniques are adapted from
[awesome-claude-code-subagents](https://github.com/VoltAgent/awesome-claude-code-subagents) by
VoltAgent (MIT): the tiers, disproving pass, and verdict from `surgeon-reviewer`; the no-invention
rules from `docs-drift-editor`; and the coverage check from `ponder-auditor`. The prompts are
written fresh, not copied.

## Install

```
./install.sh
```

Requires `jq`, and on macOS, Homebrew if the font is not installed yet. Supports macOS and Linux. Safe to rerun; run it again after adding or removing a skill. Edits to
files that are already linked take effect without rerunning it.

- Existing files, or links that point elsewhere, are reported as conflicts and nothing is changed.
- Each `agents/*.md` file is linked into `~/.claude/agents`. Other files in `agents/` are not, and a
  repo without `agents/` installs no agents.
- Dangling links in `~/.claude/skills` and `~/.claude/agents` that point into this repo are removed.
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
   - `templates/`: files the skill fills in

   There is no `hooks/` folder: `install.sh` does not register hooks.

   See [CLAUDE.md](CLAUDE.md#skill-layout) for the rules.
3. Run `./lint_skills.py`.
4. Run `./install.sh`.
5. Add the skill to the [Skills](#skills) section above.

## Add an agent

1. Create `agents/<name>.md`, with `name`, `description`, `tools`, and `model` in its frontmatter.
   The linter requires `tools` and `model`, so no agent gets every tool or inherits a model by
   accident. Give reviewers read-only tools.
2. Have a skill dispatch it, naming it in backticks (`` `my-agent` ``), or put a thin skill in front
   of it to give it a slash command. The linter warns about an agent that no skill names.
3. Run `./lint_skills.py`.
4. Run `./install.sh`.
5. Add the agent to the [Agents](#agents) section above.

## Lint skills and agents

Requires Python 3.9 or newer and PyYAML:

```
python3 -m pip install -r requirements-dev.txt
./lint_skills.py                  # every skill in skills/ and agent in agents/
./lint_skills.py skills/<name>    # one skill
./lint_skills.py agents/<name>.md # one agent
./lint_skills.py --strict         # warnings fail too
```

Exits with 0 if everything passes, 1 if problems are found, and 2 if the linter cannot run.
Skills may link to files in other skills, but not to anything else outside their own folder.
The linter also warns when a skill strays from the layout: a file at the skill root other than
`SKILL.md`, a folder other than `commands/`, `scripts/` or `templates/`, or a script outside
`scripts/`. Agents are checked for their required frontmatter, a name that matches the file name, a
description that says when to use them, and a body, and warned about a `model` that is not a known
alias (`opus`, `sonnet`, `haiku`, `fable`, `inherit`) or a full `claude-` model id, or a tool name it
does not know (MCP tools, starting `mcp__`, are accepted).

References between skills and agents are checked across the whole repo, even when you lint one
path. Both are warnings:

- **An agent no skill dispatches:** no `SKILL.md` or `commands/` file names it in backticks.
- **A skill naming a missing agent:** a paragraph that mentions agents has a hyphenated name in
  backticks that is neither an agent nor a skill. This is a heuristic, so a skill can name an agent
  in a way it misses.

## Run the tests

```
bash tests/run_all.sh             # strict lint plus every suite; reports every failure
```

Or one suite at a time:

```
bash tests/test_install.sh
bash tests/test_statusline.sh
python3 tests/test_lint_skills.py
```
