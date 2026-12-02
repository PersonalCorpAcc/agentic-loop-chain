# The Software Factory kit

This file is the kit's, and `update` keeps it current. It says how an agent reaches the factory's process; it says nothing about this repository. What this repository is, how it is built and what its rules are live in its own `AGENTS.md` and the documents that routes to: read those first, and when they and this file disagree about the repository, they win.

## Reaching the skills

Every skill is canonical in `.agents/skills/<name>/SKILL.md`, with a slash command of the same name in `.agents/commands/<name>.md`. No engine's folder is the source: each engine reads an adapter the kit writes where it looks, which names the canonical file.

- **OpenCode** reads the skills through `opencode.jsonc` and the command adapters in `.opencode/commands/<name>.md`, with the kit's plugins in `.opencode/plugins/` (tiered subagents and the subagent monitor are OpenCode-only).
- **Claude Code** reads the adapters the kit writes in `.claude/skills/<name>/SKILL.md` (and `.claude/commands/<name>.md` for a command with no skill of its name). Each names its canonical file and says to follow it.

The git and scratch-file refusals are one list, `.agents/hooks/refusals.mjs`: the OpenCode plugin enforces it, and under Claude Code a pre-tool hook the kit adds to `.claude/settings.json` does, with the same rule and fix.
- **Any other agent** has no adapter: read `.agents/skills/<name>/SKILL.md` and follow it.

OpenSpec skills may name `/opsx-propose`, `/opsx-apply`, `/opsx-archive` or `/opsx-explore`: use `plan-propose`, `plan-implement`, `plan-archive` and `plan-explore` instead, and never show the `opsx-` names to a person.

## The capabilities the loop calls

| Capability | Must | Must not |
| --- | --- | --- |
| `plan-run` | Run the whole change lifecycle and own phase order, gates, commits and output. In `unattended` mode (first token `unattended`) operate on the current HEAD only and end with the outcome line. | Require human interaction; switch, stash, fetch, pull, merge into a stage, push or delete a branch in unattended mode. |
| `plan-explore` | Investigate an idea or requirement before planning. | Write, edit or create any file, including planning artefacts. |
| `plan-propose` | Turn a work item or description into a structured change plan with tasks, assignments and dependencies. | Write anything before its confirmation checkpoint resolves. |
| `plan-implement` | Implement the tasks in a prepared plan, in parallel where the plan marks them independent. | Implement tasks the plan did not declare. |
| `plan-archive` | Archive a completed change and update the documentation it affects. | Commit or push in autonomous mode; the caller owns the git operations. |
| `plan-story` | Write a repository-aware user story with acceptance criteria grounded in real paths, components and data models. | Write files, create branches, or produce generic placeholder text. |
| `repo-verify` | Verify and repair the current branch against the repository's own checks and dependency rules. | Switch branches, push, open pull requests, create backlog items, or contact external services. |
| `repo-audit` | Audit every configured source root against the repository's rules. | Modify files, install dependencies, create backlog items, push, or contact external services. |

`plan-verification` writes the journey the loop's evidence capture replays. Engineers spawned by `plan-implement` follow the operating rules in `guardrails-generic`, and the project's own guardrails when the repository has them.

## The onboarding set

`repo-initialise`, `make-architecture`, `make-design` and `make-guardrails` are installed only when the project asked for them (the kit's `onboard` command). They draft this repository's own documents on a branch of their own and end in a pull request a person reviews; the loop never calls them.

## Install order

Install this kit before the loop's package. The loop enables its specification tooling by detecting the `openspec/` directory this kit creates, and its configuration step reads `opencode.jsonc` as strict JSON, so keep that file comment-free when it is tracked (`strict-config --check` confirms it).
