---
name: repo-audit
description: Audit every configured repository source root against the fullstack engineer's abilities and guardrails. Read-only. Invoked by the /repo-audit command.
license: MIT
metadata:
  command: "true"
---

# Repo Audit

Audit the repository without modifying files, installing dependencies, creating backlog items, pushing, or contacting external platforms.

## Guarantees

This is the `repo-audit` capability of the loop's contract. It audits every configured source root against the repository's rules. It never modifies files, installs dependencies, creates backlog items, pushes or contacts external services.

## Step 1: Load the audit rules

The rules are the repository's, and where they live depends on the engine it runs. Read
whichever of these exist, in this order, and use all of them:

1. The repository's own instructions to agents: `AGENTS.md`, then `CLAUDE.md`, then
   `.github/copilot-instructions.md`.
2. An agent definition, where the engine has one: `.opencode/agents/fullstack-engineer.md`.
3. Parse every `@skill-name` in any `## Abilities` section you found, and load every listed
   skill, guardrails first. If a referenced skill is missing, record it as a finding and
   continue with the installed abilities.

Finding none of them is not a finding about the repository: audit against what the
repository documents, and say in the summary which rules you had. Naming a file that belongs
to one engine as though every repository has it is how an audit reports its own
configuration as a defect.

## Step 2: Establish scope

1. Read `.opencode/source-roots.json` when it exists. Use its non-empty `roots` array.
2. Where it does not exist, the repository root is the scope. That is the intended
   behaviour and belongs in the summary, not in the findings: most repositories have no such
   file, and every engine but one writes none.
3. Inventory every root before judging it. Identify applications, services, libraries, tests, frontend or website projects, infrastructure, CI, package manifests, lockfiles, and generated-output rules.
4. Keep every read and command inside a configured source root or the repository root.

## Step 3: Audit every project

Apply the loaded abilities and guardrails to each discovered project. Assess:

- Architecture, module boundaries, naming, and duplicated responsibilities.
- Tests, linting, type checks, builds, CI, and whether their configured commands match the project.
- Dependency manifests, lockfiles, package-manager declarations, runtime versions, and workspace configuration.
- Security and repository hygiene, including generated files, ignored artifacts, and likely secrets in tracked files.
- Documentation and configuration drift across `AGENTS.md`, architecture/design documents, project scripts, and CI.

For dependency findings, identify the exact manifest and lockfile involved. State the repository-defined remediation and immutable dependency validation command; never run a mutation-capable install during this audit.

## Step 4: Report

Deduplicate findings across roots and report them grouped by project. Every finding must include:

- Severity: critical, high, medium, or low.
- Affected root and path.
- Evidence and the applicable guardrail or ability, when one exists.
- Impact and a concrete remediation or verification command.

End with the projects audited, checks that could not run and why, and a short prioritized remediation list. If no findings exist, state that explicitly and list residual verification gaps.
