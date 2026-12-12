# Handoff Skill: Design

> **Historical (2026-12-12):** The handoff skill was removed from this repo and rebuilt as the separate Redrover plugin. Kept for history; nothing described here ships from this repo anymore.

Date: 2026-12-11
Status: Approved 2026-12-11

## Intent

Claude Code's built-in memory keeps durable facts, and `claude --resume` replays a whole transcript.
Neither gives a fresh session a compact, actionable picture of *where a piece of work stands*. The
user wants a command that captures that picture in a consistent format at the end of a session, picks
it up at the start of the next one, and can recall older handoffs on demand.

## Goals

- `/handoff create` writes a structured snapshot of the current work.
- `/handoff resume` loads the newest snapshot (or a chosen one), reports drift since it was written,
  summarizes it, and continues the work on confirmation.
- `/handoff list` shows the project's past handoffs so one can be chosen.
- Handoffs never land inside a repository and are separated per project automatically.
- Locating handoff files is deterministic and covered by tests.

## Non-goals

- Pruning, archiving, or editing old handoffs. Every handoff is immutable once written.
- Sharing handoffs across machines or between projects.
- Replacing auto-memory or `claude --resume`.
- Triggering automatically (on session end, compaction, and so on). The command runs only when typed.

## Anti-goals

- A handoff that is committed to a repo by accident.
- Handoffs silently split across several folders because the path was derived inconsistently.
- Secrets (tokens, passwords, keys) copied into a handoff from error output or the environment.
- Any mention of the reference command's URL or author anywhere in this repo. The create and resume
  flows below were adapted from a public reference; it is not to be cited.

## Constraints

- Ships as a skill in `skills/`, linked by the existing `install.sh` (which links the whole skill
  folder, so sibling files ship with it). Must pass `./lint_skills.py --strict`.
- Follows the repo's `CLAUDE.md`: `README.md` is updated in the same change.
- macOS and Linux, same as `install.sh`. Bash plus standard tools (`git`, `sed`, `awk`, `date`); no
  new dependencies.

## Approaches considered

| Approach | Trade-off | Outcome |
|---|---|---|
| A. One `handoff` skill, all logic as prose instructions | Fewest files; but path encoding, timestamping, and parsing are re-derived by the model every run, and nothing is testable | Rejected |
| **B. One `handoff` skill plus a `handoff.sh` helper** | One extra file to keep in step with the prose; deterministic, fails loudly, unit-testable | **Chosen** |
| C. Three skills (`handoff-create`, `-resume`, `-list`) | Each is tiny; but invocation becomes `/handoff-create`, not `/handoff create`, and the path logic is shared or tripled | Rejected |

B was chosen because the failure that matters most, handoffs scattered by inconsistent paths, is
exactly what a script makes deterministic and testable, while judgement about content stays with
Claude.

## Design

### Files

```
skills/handoff/
  SKILL.md               # frontmatter + dispatch on the first argument
  commands/create.md     # create flow and the handoff template
  commands/resume.md     # resume flow
  commands/list.md       # list flow
  scripts/handoff.sh     # deterministic helper
tests/test_handoff.sh
```

### Invocation

- `SKILL.md` frontmatter: `name: handoff`, `disable-model-invocation: true` (typed only, like
  `prepare-commit`), and an `argument-hint` of `create [focus] | resume [timestamp|keyword] | list`.
- `SKILL.md` reads the first word of `$ARGUMENTS` and follows `create.md`, `resume.md`, or `list.md`.
  The rest of `$ARGUMENTS` is passed to that flow.
- A missing or unknown subcommand prints the three usages and stops.

### No permission prompts (decided with the user)

All three commands must run without a single permission prompt in normal use.

- Every read and write under `~/.claude/projects/` goes through `handoff.sh` (`save`, `show`,
  `list` and so on). Claude never uses its own Read or Write tools on handoff files, so only the
  script needs approval, and the script refuses paths outside the project's handoff folder.
- `SKILL.md` frontmatter `allowed-tools` pre-approves, while the skill is active:
  - running `handoff.sh` from the skill's own folder;
  - the read-only git commands the create flow uses: `git status`, `git diff`, `git log` and
    `git rev-parse`.
- The builder must confirm two things against the current Claude Code skill documentation, because a
  wrong guess here brings the prompts back:
  - the exact `allowed-tools` pattern syntax for a script command with arguments, including piped
    stdin to `save`;
  - how `SKILL.md` refers to its own folder: a variable for the skill folder if Claude Code offers
    one, otherwise `~/.claude/skills/handoff/scripts/handoff.sh`, the link `install.sh` creates.
- The manual verification below includes checking that no prompts appear.

### Storage (decided with the user)

- Folder: `~/.claude/projects/<encoded-path>/handoff/`, beside Claude Code's own transcripts and
  `memory/` for the same project.
- `<encoded-path>`: the git repository root (`git rev-parse --show-toplevel`) if inside one, otherwise
  the current directory, with every character outside `[A-Za-z0-9]` replaced by `-`. This matches how
  Claude Code names that folder (`/Users/x/current_programs/claude` →
  `-Users-x-current-programs-claude`). Using the repo root means starting a session in a subdirectory
  still reaches the same handoffs. A git worktree has its own root and therefore its own folder; that
  is accepted.
- File name: `handoff-YYYYMMDD-HHMMSS.md`, local time. Sorts chronologically; no colons.

### Handoff file format

Flat frontmatter, one `key: value` per line, single-line values, so `handoff.sh` can parse it
without a YAML library:

```
---
title: Short description of the work
created: 2026-12-11T14:30:05-06:00
project: /absolute/path/to/repo/root
branch: main            # "none" outside git
commit: 93528e5...      # full SHA at create time; "none" outside git
status: in-progress     # one of: in-progress, blocked, done
---
```

Body sections, in order. Empty sections are omitted, except **Failed Approaches**, which is always
present and says "None" when nothing failed.

1. **Goal**: what the work is for, in a sentence or two.
2. **Completed**: checklist.
3. **Not Yet Done**: checklist.
4. **Failed Approaches**: what was tried, why it failed, and why the current approach is better.
5. **Key Decisions**: table of decision and rationale, including user preferences voiced in the
   session.
6. **Current State**: what works, what is broken, and uncommitted changes.
7. **Files to Know**: table of repo-relative path and why it matters.
8. **Code Context**: key signatures, data shapes, and non-obvious logic, shown as code rather than
   described.
9. **Resume Instructions**: numbered steps with exact commands, expected results, and what to check
   if a step fails.
10. **Setup Required**: environment, services, credentials needed (named, never their values).
11. **Warnings**: traps the next session must avoid.

Writing rules: quote error messages exactly; use repo-relative paths; show code, don't paraphrase
it; be concise; **never write secret values** (tokens, passwords, keys, connection strings). Redact
them as `<redacted>`, even inside quoted errors.

### `handoff.sh` interface

Every subcommand prints its result to stdout. Errors go to stderr with a non-zero exit. Exit codes:
`0` success, `1` not found or no match, `2` usage error, `3` ambiguous match.

| Subcommand | Behavior |
|---|---|
| `directory` | Prints the handoff folder path. Does not create it. |
| `save` | Reads a complete handoff from stdin, checks that its frontmatter is well formed (see Malformed files), creates the folder if needed, writes `handoff-<now>.md`, and prints the path. Fails with `2` on malformed input and with `1` if that file already exists (two saves in one second). Nothing is written on failure. |
| `show <file>` | Prints the file. Refuses (`2`) any path outside this project's handoff folder. |
| `latest` | Prints the newest handoff path (by file name). Exit `1` with a message if there are none. |
| `find <query>` | If `query` is a prefix of a file's timestamp (`20261211`, `20261211-1430`), match on that; otherwise match it case-insensitively as a substring of `title`. One match: print its path. None: exit `1`. Several: print them one per line and exit `3`. |
| `list` | Prints a table, newest first: timestamp, status, branch, title. No handoffs: prints a "no handoffs for <project>" line and exits `0`. |
| `drift <file>` | Compares the file's `branch` and `commit` with now and prints one line per finding: branch changed (from → to); N commits since; the saved commit is no longer in history (rebased or reset); the saved branch no longer exists; uncommitted changes present; or "no drift". Outside git, or when the file says `none`, prints "drift not checked: not a git repository". See drift rules below. |

**Drift rules.** Every check is made against the *saved branch*, not HEAD, so an ordinary branch
switch is never mistaken for rewritten history:

- Branch changed: the current branch differs from the saved one.
- N commits since: `git rev-list --count <commit>..<saved branch>`, reported only when the saved
  commit is an ancestor of the saved branch tip.
- History rewritten: the saved commit is missing from the repository, or it is not an ancestor of
  the saved branch tip.
- Saved branch gone: the saved branch no longer exists locally. The commits-since and rewrite checks
  are then skipped.
- Uncommitted changes: `git status --porcelain` is not empty.

**Malformed files.** A handoff is malformed if its frontmatter block is missing or lacks `title`,
`branch` or `commit`. `latest` works from file names alone, so it never parses frontmatter. `list`
and `find` print one stderr line per malformed file (`malformed handoff: <file>: <reason>`) and keep
going. Their exit code reflects only the listing or match result, so one broken file never blocks
resuming the others. `drift` on a malformed file exits `1` with the reason. `list.md` and
`resume.md` show any stderr lines to the user.

### Create flow (`create.md`)

1. Gather context: `git status`, `git diff --stat`, `git log --oneline -5` (skipped outside git), the
   current branch and full HEAD SHA, and a review of the conversation for goal, progress, failed
   attempts, decisions, preferences, and verbatim errors. Text after `create` is a focus hint for
   what to emphasize.
2. Compose the handoff in the format above and pipe it to `handoff.sh save` (a heredoc). Claude never
   writes the file with its own file tools.
3. Reply with the path `save` printed, the title and the status. Nothing else is written or committed.

### Resume flow (`resume.md`)

1. Resolve the file. No argument: `handoff.sh latest`. Argument: `handoff.sh find <argument>`. On
   exit `3`, show the matches and ask which one. On exit `1`, say no handoff was found and stop. Do
   not search elsewhere.
2. Read the file in full with `handoff.sh show <file>`, not with Claude's own file tools.
3. Run `handoff.sh drift <file>`.
4. Show a short summary: title, created time, goal, completed and remaining counts, the first resume
   step, and any drift findings, with significant drift (branch changed, saved commit missing) called
   out prominently.
5. Ask whether to continue.
6. On yes: treat Failed Approaches as off-limits unless the user says otherwise, honor Key Decisions
   and Warnings, and start at the first Resume Instructions step unless redirected. Ask instead of
   guessing when something critical is unclear.
7. Never modify or delete the handoff file.

### List flow (`list.md`)

Run `handoff.sh list`, show the table, and finish with one line on how to load one:
`/handoff resume <timestamp>` or `/handoff resume <word from the title>`.

### Testing

`tests/test_handoff.sh`, in the style of `tests/test_statusline.sh`: a temporary `HOME`, temporary
git repos, and `GIT_CONFIG_GLOBAL=/dev/null`. It covers:

- path encoding: special characters; repo root vs subdirectory; non-git directory
- `save`: creates the folder; writes stdin verbatim; rejects malformed frontmatter and writes nothing;
  a collision in the same second fails
- `show`: prints a handoff; refuses a path outside the handoff folder, including `..` tricks
- `latest`: empty and populated
- `find`: timestamp prefix, title substring, case-insensitivity, no match, and the ambiguous match
  exit code
- `list`: ordering; empty folder; one malformed file alongside good ones
- `drift`: none; new commits; branch change; rewritten history; uncommitted changes; non-git

The prose flows are verified manually (see below).

### README changes

- Add `handoff` to the Skills table (purpose; triggers: "Only with `/handoff create`, `/handoff resume`,
  or `/handoff list`").
- Add `bash tests/test_handoff.sh` to "Run the tests".
- Add a short "Handoffs" section: where files are stored, naming, the three commands.
- Add `docs/` to the "What this repo ships" table as design notes (not installed).

### Manual verification

Run `/handoff create` in this repo mid-task and inspect the file. Then, in a new session:
`/handoff list`, `/handoff resume`, and `/handoff resume <title word>`. Make a commit in between to
see drift reported. Every step must finish without a permission prompt; start one session in a
fresh project folder to make sure no earlier approval is hiding a prompt.

## Calls made by Claude (open to change)

- Git repo root, not the current directory, determines the folder.
- Frontmatter added, including the full commit SHA used for precise drift detection.
- `status` limited to `in-progress`, `blocked`, `done`.
- Secrets are redacted in handoffs.
- Timestamp in local time; a same-second collision fails rather than adding a suffix.
- Drift is checked against the saved branch, not HEAD.
- Malformed files are reported on stderr and skipped by `list` and `find`; they don't block the rest.

## Known risk

Claude Code removes old session transcripts after `cleanupPeriodDays` (default applies; not set
here). The sibling `memory/` folder has survived so far, which suggests other subfolders are left
alone, but this has not been confirmed. If handoffs disappear, move the root to
`~/.claude/handoffs/<encoded-path>/`; only `handoff.sh directory` would change.

## Left to the builder

- Exact wording of the prose files and the usage message.
- Internal structure of `handoff.sh` and the column formatting of `list`.
- Test helper structure.
