---
name: review-architecture
description: Reviews the architecture of existing code through the read-only architecture-reviewer agent and reports layering, boundary, dependency, and pattern findings. Use when the user types /review-architecture. Not for planning new software, which is plan-architecture, or for reviewing a diff.
argument-hint: "[path ...] [focus]"
disable-model-invocation: true
---

# Review Architecture

Sends existing code to the `architecture-reviewer` agent for a review in a fresh context, then
reports the results. Arguments, if any: $ARGUMENTS

Follow the user's CLAUDE.md throughout. It outranks anything here.

## Boundaries

- **Review only.** Never edit, move, or refactor code during this skill, even for an obvious
  problem. The findings are recommendations for the user to act on.
- **Keep the reviewer's context fresh.** Brief it with facts only: paths, focus, and where the
  rules live. Never pass your own opinion of the code, which would bias the review.

## 1. Settle the scope

Split `$ARGUMENTS` into paths that exist under the repository root and, from the rest, a focus.
If no paths were given, ask which ones to review, and suggest the main source folder. Confirm the
scope before dispatching when it is the whole repository, because the review is long.

## 2. Dispatch the reviewer

Dispatch the `architecture-reviewer` agent with:

- the absolute repository root
- the scope paths
- the focus, or `none`

If the agent type is not available, stop and tell the user to run `./install.sh` from their
Claude config repo. Do not review in this conversation instead.

## 3. Report

If the report lacks a `COVERAGE:` line or a `## Findings` section, say the review came back
malformed, show what was returned, and stop.

Otherwise, give the user:

1. The coverage line, and anything under **Not covered**
2. Every finding, as returned, grouped by rank. Do not drop or merge any.
3. The map, if the scope had more than a handful of units
4. Your recommendation of which findings to take on first, and why. Mark it as your opinion.

End by offering next steps, such as planning a refactor or recording a decision as an ADR. Start
none of them without the user's go-ahead.
