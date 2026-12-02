---
name: plan-implement
description: Implement tasks from a plan. OpenSpec-annotated tasks (from plan-propose) run as parallel subagent waves. Load when implementing a prepared plan. Invoked by the /plan-implement command (interactive) and the plan-run pipeline (autonomous).
license: MIT
metadata:
  command: "true"
  command-mode: "interactive"
  command-with: "`start_from: branch` (the full protocol, including branch creation)"
  command-arguments: "true"
---

# Plan Apply

## Guarantees

This is the `plan-implement` capability of the loop's contract. It implements the tasks in a prepared plan, in parallel where the plan marks them independent. It never implements tasks the plan did not declare, and with `start_from: load-plan` it creates no branch and works on the current HEAD.

## Input

The caller provides (all optional):
- A mode (see below). Default: `interactive`.
- A `start_from` hint: `branch` (default, full protocol from step 1) or `load-plan` (the caller already created the feature branch; skip step 1).

## Modes

- `interactive` (default): report progress to the user and surface failures for their decision.
- `autonomous`: do not return control between waves; keep looping until every task is DONE or the progress guard / retry limit trips. On a stall or exhausted retry, stop the wave loop and report to the caller (whose failure policy governs). When all tasks are DONE, the APPLY stage is complete. Hand control back to the caller (the `/plan-run` pipeline) so it continues with the next phase. Do not end the turn here; "report N/N tasks" is a stage boundary, not a finish line.

## Plan source detection

1. Check if an OpenSpec change exists: inspect `openspec/changes/` for an active change folder with a `tasks.md`.
2. If found and tasks have `<!-- agent` annotations (written by `plan-propose`): OpenSpec mode. Follow the protocol below. Annotated tasks run in subagent waves. They never become sequential lead work because the task count seems small, the lead prefers direct implementation, or a worker has not yet been inspected.
3. If found but its tasks carry no `<!-- agent` annotations (the change was written without `plan-propose`): annotate them first, following Step 2 of the `plan-propose` skill and its task annotation reference, and write the annotations into `tasks.md`. Then follow OpenSpec mode. Unannotated OpenSpec tasks never become sequential lead work.
4. If no OpenSpec change exists: stop and say so. A plan to implement is an OpenSpec change; `plan-propose` writes one.

## OpenSpec mode: parallel subagent waves

Load `@openspec-apply-change` skill and follow its instructions, replacing Step 6 (Implement) with the protocol below.

**Step 6: Implement via native subagent waves. Replace the default step 6 with this protocol.**

You are the lead. You orchestrate from this session only; you spawn workers with the native `task` tool. Workers are ephemeral (one batch, then they exit) and navigable (`ctrl+x` arrow down, left/right arrows). There is no board, no claiming, no merging, no external dashboard.

Core rule: push, don't pull. A worker is born with its work: every `task()` spawn prompt contains the exact task IDs and text it must do. There is no claim step, so a worker can never sit idle waiting for an assignment.

**1. Branch.** Create `feature/{change-slug}` if not already on one. Skip this step entirely when the caller passed `start_from: load-plan`: then no branch is created or checked, and the current HEAD, named or detached, is where every commit lands.

**2. Load the plan and workers.** Parse `tasks.md`. Each task carries `<!-- agent, depends_on, touches -->` (from `plan-propose`). Inspect `.opencode/agents/` for each base engineer and its generated `.<tier>.md` variants. The tier-suffixed name in an annotation (for example, `backend-engineer.build`) is the worker to spawn: `subagent-tiers` resolves its model at startup and registers it as `mode: subagent`. Read `.agents/kit.json` -> `agents.maxConcurrent` (the wave cap, 1 to 5).

Before hydrating the Todo board, resolve every task's annotated worker. If any task has a blank agent annotation, its base template is missing, or its tier variant is unavailable, stop the APPLY stage and report the task ID, expected worker, and missing file. Do not replace the worker with `fullstack-engineer`, `general`, or the lead session.

**3. Hydrate the Todo board.** `todowrite` one item per task: `pending`. The Todo pane is the visible subagent board (opencode plugins cannot draw a custom pane, so the native Todo widget is the live UI). While a task is in flight, its label must carry the worker: `<agent> · <model>`: so the pane shows which agent on which model is doing what. The Todo list is a projection only: never read it for recovery; rebuild it from `tasks.md` and git and `.opencode/kit-run.json`.

**4. Worker context.** Before each wave, derive file-disjointness from `touches:` globs and `git diff`.

<!-- KIT-OPTIMISATION-CODEGRAPH-START -->

<!-- KIT-OPTIMISATION-CODEGRAPH-END -->

<!-- KIT-OPTIMISATION-MEMORY-START -->

<!-- KIT-OPTIMISATION-MEMORY-END -->

**5. The wave loop.** Repeat until no tasks remain:

```
eligible = unchecked tasks whose every depends_on is DONE (committed/checked)
if eligible is empty but tasks remain  -> STALL: report blocked tasks + the failed
                                           dependency causing it, then STOP.
groups   = pack eligible tasks that share a file (touches and gathered context)
            into ONE worker each, to run sequentially (the worker uses the task's `agent`)
wave     = pick groups whose file-sets are pairwise DISJOINT, capped at maxConcurrentAgents
            (you enforce the cap: opencode runs every task() you emit at once)
```

**6. Context per group.** For each group, gather the task text, relevant plan decisions, and source context needed to implement it.

**7. Spawn the wave: one assistant turn, multiple `task()` calls (they run in parallel).** For each group:
- `subagent_type` = the task's `agent` exactly as written in `tasks.md` (e.g. `frontend-engineer.build`, `backend-engineer.fast`). It is the tier-suffixed `mode: subagent` worker created by `subagent-tiers`. Worker resolution happened in step 2; a missing worker stops the stage before spawning. `fullstack-engineer`, `general`, and the lead session are not fallbacks for annotated implementation work.
- `description` = `"<task-ids>: <short label>"` (e.g. `"2.1,2.2: RPC endpoints"`) so the subagent is legible in the left/right list and the monitor.
- `prompt` must contain the exact task IDs and text plus the gathered context. The worker follows the Engineer workflow defined in `@guardrails-generic`; do not restate it in the prompt. **Worker output discipline:** instruct each worker to return a compact summary: what it changed (file names, not contents), pass/fail status of any verification it ran, and any blockers. Workers must NOT return file contents or full diffs as their result — the lead can `git diff` if needed.
- Flip each spawned task's Todo item to `in_progress` and prefix its label with `<agent>: ` (e.g. `frontend-engineer.build: 2.1 Consolidate logic`) so the running worker is visible in the Todo pane. On completion, drop the prefix and mark `completed`.

**8. Collect the wave.** Each foreground `task()` returns its result to you. For each group:
- success: stage only the files the group wrote, each named on its own, never a directory or a glob: list them with `git status --porcelain --untracked-files=all -- <touches>` and commit `"{ids}: {summary}"` in a single tool call (`git add -- <each listed file> && git commit -m "..."`); mark its Todo items `completed`; check `[x]` in `tasks.md`.
- error / empty: revert, delete and stash nothing. A `touches` glob can match a path somebody else changed, and the run may only stage and commit what it wrote (contract: plan-run-unattended). Leave the group's partial changes unstaged in the working tree, where the caller's gate and the report show them. Mark `failed` and record the reason and the paths the group wrote in `tasks.md`; `.opencode/kit-run.json` is owned by the monitor plugin. Then retry once with a shorter prompt; the retry starts from those partial changes, which are this run's own. Still failing: leave failed and surface it, naming the uncommitted paths; do not loop.
- A failed group only blocks its dependents; unrelated tasks keep flowing.

**9. Progress guard.** If a full wave moved zero tasks to DONE: STOP (do not re-spawn the identical failing set). Otherwise recompute `eligible` and loop to step 5.

**10. Verify.** In this (lead) session, run the project's lint, typecheck, test, build, and proposal-required validation commands, and the diff budget: `node .opencode/scripts/diff-budget.mjs --base <ref>` with the ref the work started from (`START_HEAD` under `plan-run`, else the base branch). Every command must exit 0. On failure, reopen the offending tasks (uncheck, mark failed) so they re-enter `eligible` and run another wave. When every task is checked, no eligible task remains, and every command passes, report `VERIFIED` to the caller.

**11. Close.** Mark all `tasks.md` checkboxes, run `openspec status --change "<name>" --json`, and report progress (N/M tasks). The wave state in `.opencode/kit-run.json` persists for resume.

Resume: re-loading this skill after any crash recomputes DONE / FAILED / eligible from `tasks.md`, git, and `kit-run.json` and continues. State is on disk, not in this conversation.
