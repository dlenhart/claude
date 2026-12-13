# Project Instructions

These instructions apply only to this repo. Global instructions live in `home/CLAUDE.md`.

## Keep the README in Sync
- **Source of truth**: `README.md` is the source of truth for what this repo ships
- **Update with every change**: Whenever a skill, agent, script, or any other config in this repo is added, removed, or changed, update `README.md` as part of the same change
- **Definition of done**: A skill or behavior change that isn't reflected in `README.md` is incomplete
- **Committing**: Do not commit a change without its `README.md` update unless I explicitly say to skip it

## Skill Layout
Every skill in `skills/<name>/` follows this layout. Create only the folders a skill needs.

```
skills/<name>/
  SKILL.md        # frontmatter and entry point; the only file at the skill root
  commands/       # one .md per subcommand flow (e.g. commands/create.md for /<name> create)
  scripts/        # executables the skill runs: .sh, .py and so on, mode 755
  templates/      # files the skill fills in or copies (e.g. an ADR template)
```

- **SKILL.md stays thin**: frontmatter, routing to `commands/`, and rules that apply to every flow
- **Link with relative paths** from `SKILL.md` (`[commands/create.md](commands/create.md)`); call scripts by their installed path (`~/.claude/skills/<name>/scripts/<script>`) so `allowed-tools` patterns match
- **Scripts get tests** in `tests/test_<name>.sh` (or `.py`); prose in `commands/` is verified manually
- **Enforced by the linter**: `./lint_skills.py` warns on files at the skill root other than `SKILL.md`, folders outside this layout, and scripts outside `scripts/`; `--strict` makes those failures
- **No `hooks/` folder**: `install.sh` does not register hooks, so a hook script in a skill would never run. A skill that needs a hook is a case for the next rule
- **New folder kinds**: if a skill needs something that fits none of these folders, raise it before adding a folder, and update this section, `LAYOUT_DIRECTORIES` in `lint_skills.py`, and `README.md` together

## Agent Layout
Each subagent is one file, `agents/<name>.md`, linked into `~/.claude/agents/` by `install.sh`.

- **State tools and model explicitly**: the linter requires both and warns on unknown model or tool names; reviewers get read-only tools and no `Bash`
- **Fixed output format**: an agent reports to the skill that dispatched it, so its report starts with a parseable status line (e.g. `VERDICT:`) and has fixed sections
- **Facts in, not opinions**: the dispatching skill passes paths, diffs, and intent, never its own view of the code
- **Invoked by skills**: every agent is dispatched by a skill that names it in backticks, and the linter warns on an agent no skill names or a skill naming an agent that does not exist; an agent a user should start by hand gets a thin skill in front of it for a slash command
