# Create a handoff

Write a snapshot of where the current work stands, so a fresh session can pick it up without this
conversation. Any text after `create` is a focus hint: give that part of the work extra weight.

## 1. Gather

- If this is a git repository, run `git status`, `git diff --stat` and `git log --oneline -5`.
- Go back over the conversation for:
  - the goal
  - what got done
  - what is left
  - what was tried and abandoned, and why
  - decisions and the reasons behind them
  - preferences the user stated
  - errors and how they were resolved

## 2. Compose

Frontmatter holds exactly two fields. The script adds `created`, `project`, `branch` and `commit`
itself, and rejects a handoff that already sets them.

```
---
title: <one line naming the work>
status: <in-progress | blocked | done>
---
```

Then these sections, in this order. Leave out any section with nothing to say, **except Failed
Approaches**, which is always present and says `None` when nothing was abandoned.

1. **Goal**: what the work is for, in a sentence or two.
2. **Completed**: a checklist of finished items.
3. **Not Yet Done**: a checklist of what remains.
4. **Failed Approaches**: each thing tried, why it didn't work, and why the current direction is
   better. This is what stops the next session from walking into the same wall.
5. **Key Decisions**: a table of decision and rationale, including preferences the user voiced.
6. **Current State**: what works, what is broken, and what is uncommitted.
7. **Files to Know**: a table of repo-relative path and why it matters.
8. **Code Context**: signatures, data shapes and non-obvious logic, as code blocks rather than
   descriptions.
9. **Resume Instructions**: numbered steps with exact commands, what each should produce, and what
   to check when it doesn't.
10. **Setup Required**: tools, services, environment variables or credentials needed, by name only.
11. **Warnings**: traps the next session must not fall into.

How to write it:

- Quote error messages exactly.
- Use paths relative to the repo root.
- Show code; don't paraphrase it.
- Keep it tight. Someone resuming wants facts, not narrative.
- **Never write a secret value**: tokens, passwords, keys, connection strings. Replace each with
  `<redacted>`, even inside a quoted error.

## 3. Save

Pipe the handoff to the script with a quoted heredoc, so nothing in it gets expanded:

```
~/.claude/skills/handoff/scripts/handoff.sh save <<'HANDOFF'
---
title: ...
status: ...
---
...
HANDOFF
```

If the body itself contains a line reading exactly `HANDOFF`, pick a different delimiter.

## 4. Report

Reply with the path the script printed, the title and the status. Nothing else is written, and
nothing is committed.
