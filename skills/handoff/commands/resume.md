# Resume from a handoff

All commands below run `~/.claude/skills/handoff/scripts/handoff.sh`, written here as `handoff.sh` for
brevity. Always call it by the full path.

## 1. Find the handoff

- No argument after `resume`: run `handoff.sh latest`.
- Otherwise: run `handoff.sh find <the rest of the arguments>`. A handoff matches when its
  timestamp starts with the query (`20261211`, `20261211-1430`) or when every word of the query
  appears in its title, in any order, ignoring case.

Then act on the exit code:

- `0`: the one path printed is the handoff.
- `3`: several matched, and their paths are printed newest first. Run `handoff.sh list` and show
  only the rows whose timestamps appear in those paths, so the user can choose by title. Ask which
  one, then continue with that path.
- `1`: nothing was found. Say so and stop. Don't look anywhere else.

If stderr has `malformed handoff:` lines, show them to the user too.

## 2. Read it and check drift

- Run `handoff.sh show <path>` and read the whole handoff.
- Run `handoff.sh drift <path>` to see how the repository has moved since the handoff was written.

## 3. Summarize and ask

Show a short summary:

- **Drift first**, and prominently, if drift printed `branch changed`, `history rewritten` or
  `saved branch no longer exists`. The handoff may not match the code any more.
- The title and when it was created.
- The goal.
- How many items are completed and how many remain.
- The first Resume Instructions step.
- Any other drift lines: new commits, uncommitted changes.

Then ask whether to continue from there.

## 4. Continue

Once the user says yes:

- Treat everything under **Failed Approaches** as off-limits unless the user says otherwise.
- Honor **Key Decisions** and **Warnings**.
- Start at the first **Resume Instructions** step unless the user points elsewhere.
- When something critical is unclear or contradicts what you find in the code, ask. Don't guess.

Never modify or delete the handoff. Run `/handoff create` to record new progress.
