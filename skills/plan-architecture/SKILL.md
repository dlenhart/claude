---
name: plan-architecture
description: Plans the architecture of new software or a major new subsystem before any code is written. Use when starting a new application, service, library, or subsystem, or when choosing its structure, layers, module boundaries, or design patterns. Not for bug fixes, small features, or reviewing existing code.
---

# Plan Architecture

Settles how software is structured, after what to build is understood and before implementation is
planned. Write no product code, scaffolding, or configuration while this skill is active.

Follow the user's CLAUDE.md throughout. It outranks anything here.

## Working with other skills

- **Requirements come first.** If what to build is still unclear, settle that before starting,
  using `superpowers:brainstorming` when it is available.
- **This skill owns the structure.** Inside a brainstorming session, steps 3 to 8 stand in for its
  comparison of approaches and its design document. Do not produce a second set.
- **Planning comes after.** Hand off to `superpowers:writing-plans`, when available, only once the
  user approves in step 9.

## Choose the size

Propose one, say why, and let the user override it.

| Size | Fits | Output |
|---|---|---|
| **Compact** | One deployable, few modules, little that is hard to undo | One-page overview; ADRs only for commitments others depend on, such as stored data formats, public interfaces, or the platform |
| **Full** | Several modules or deployables, shared data, or a long expected life | Overview plus an ADR for every hard-to-reverse decision |

Every step applies to both sizes. A compact plan answers each in a few lines. Move up a size if the
work turns out larger than it looked.

## 1. Frame the problem

In an existing project, read the code, documents, and earlier ADRs first. Never ask what they
already answer.

Establish the purpose, the users, the fixed constraints (platform, language, team, deadline,
existing systems), and the non-goals.

Then rank the three to five qualities that matter most here. Give each a scenario that a design can
pass or fail:

- Weak: "It should be extensible."
- Useful: "Adding an export format changes one module and no existing tests."

Mark every assumption as an assumption. Ask the user about the ones that would change the design.

## 2. Find change and permanence

List two things:

- **Likely changes:** what will probably vary, and what makes that likely. Boundaries belong here.
- **Costly commitments:** what is expensive to undo, such as stored data formats, public
  interfaces, platform choices, and where data is owned.

Spend design effort on the costly commitments. Keep everything else easy to replace.

## 3. Compare architectures, then stop

Present two or three real candidates. One must be the simplest structure that could work. Leave out
any the constraints rule out, and say so in a line.

For each candidate give a short sketch, how it fares on every scenario from step 1, what it makes
harder, and what it costs to leave later. Compare them in a table.

Recommend one. Label what is fact and what is opinion.

**Stop here. Continue only after the user chooses.**

## 4. Design the chosen architecture

Cover:

- **Modules:** one sentence of responsibility each. Needing "and" suggests two modules.
- **Dependency direction:** which modules may know about which. Core logic must not depend on
  delivery, storage, or vendor details. State any exception and its reason. No cycles.
- **Data ownership:** exactly one module writes each piece of data. Name it.
- **Contracts:** what crosses each boundary, which side defines it, what it validates, and which
  exceptions it raises.
- **Interaction style:** direct call by default. Justify anything asynchronous by naming what it
  buys and how ordering, duplicates, and partial failure are handled.

Draw the modules and their dependencies as a Mermaid diagram whose arrows mean "depends on".

When the software is deployed or operated by someone, also cover deployment, rollback, and how a
failure is noticed.

## 5. Keep a pattern ledger

Name every GoF and architectural pattern in the design, so the vocabulary is shared:

| Pattern | Where | Force that requires it | What it costs | Simpler option it beat |
|---|---|---|---|---|

The force must be a scenario from step 1, a likely change from step 2, a testing need, or a standing
rule of the user's. If the row cannot be completed, remove the pattern.

A pattern the user prefers by rule still gets a row. If its cost looks out of proportion, raise that
once, then defer.

## 6. Stress the design

Trace each of these through the modules on paper:

1. Every scenario from step 1
2. Every likely change from step 2, listing the modules it touches
3. For each module and external dependency: it is slow, unavailable, or returns bad data
4. Edge cases: empty, duplicate, concurrent, interrupted partway, unauthorized, and far larger than
   expected

For every failure, state where it surfaces and what the user sees. A silently absorbed failure is a
defect in the design.

Return to step 4 if a scenario fails, a change spreads further than its size warrants, or a cycle
appears. If the chosen architecture itself cannot pass, stop and discuss it before switching.

## 7. Mark the testing seams

Plan where each part is verified, for the overview:

| Part | Verified by | Seam that makes it possible |
|---|---|---|

Core logic should be unit testable on the host with no network, database, or interface running. Use
integration tests where behavior lives in the interaction. List what the user verifies by hand, with
the steps. Core logic with no seam is a reason to return to step 4.

## 8. Record the decisions

Write to `docs/architecture/` in the project being planned:

- `overview.md`: framing, scenarios, modules, diagram, data ownership, contracts, pattern ledger,
  stress results, testing seams, open questions
- `decisions/NNNN-short-title.md`: one per decision the chosen size calls for, using the
  [ADR template](templates/adr-template.md)

Continue the existing numbering. Never rewrite an accepted ADR to change its decision; add a new one
that supersedes it. If the project already keeps these documents elsewhere, follow the project.

Leave committing to the user.

## 9. Stop for approval

Give the user the file paths, the decisions that most deserve scrutiny, the assumptions still
unverified, and the strongest argument against this design.

**Do not plan or begin implementation until the user approves.** Then mark the ADRs as accepted.
