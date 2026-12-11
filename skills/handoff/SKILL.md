---
name: handoff
description: Saves, lists and resumes handoffs, snapshots of where a piece of work stands, stored per project outside the repo. Use when the user types /handoff create, /handoff resume, or /handoff list.
argument-hint: "create [focus] | resume [timestamp|keyword] | list"
disable-model-invocation: true
allowed-tools: Bash(~/.claude/skills/handoff/scripts/handoff.sh:*), Bash(git status:*), Bash(git diff:*), Bash(git log:*)
---

# Handoff

Arguments: $ARGUMENTS

Read the first word of the arguments and follow the matching flow, passing the rest of the
arguments along:

- `create`: follow [commands/create.md](commands/create.md)
- `resume`: follow [commands/resume.md](commands/resume.md)
- `list`: follow [commands/list.md](commands/list.md)

Anything else, including no arguments, means: show these usages and stop.

```
/handoff create [focus]
/handoff resume [timestamp | words from the title]
/handoff list
```

## Rules for every flow

- Handoffs live in `~/.claude/projects/<project>/handoff/`. Read and write them **only** through
  `~/.claude/skills/handoff/scripts/handoff.sh`, called by that exact path. Never use your own file tools on
  them. That is what keeps these commands free of permission prompts.
- When the script exits non-zero, show its stderr to the user and stop, unless the flow you are
  following says what to do with that exit code. Do not work around a failure by hand.
- Never edit or delete a handoff. Each one is a fixed record.
- Follow the user's CLAUDE.md throughout. It outranks anything here.
