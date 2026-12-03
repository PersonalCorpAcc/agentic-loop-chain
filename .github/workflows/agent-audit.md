---
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/workflows/agent-audit.md. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
env:
  REPO_RULES: "Install with the lockfile frozen; an install that resolves a different tree is not reproducing the change under review. Run scripts through pnpm rather than npx, or a second package manager's lockfile appears in the diff."
  REPO_AUDIT_SKILL: repo-audit
  REPO_AUDIT_COMMAND: repo-audit
  PLAN_STORY_SKILL: plan-story
  AUDIT_MARKER: "<!-- agent-audit -->"
  # The size a filed report may be, by the same measure refine's guard reads (feature 009 FR-019).
  # 0 is off, the default: the report holds five to seven findings, as it always has.
  ISSUE_MAX_BYTES: "0"
  ISSUE_MAX_WORK_UNITS: "0"
  GIT_AUTHOR_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_AUTHOR_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
  GIT_COMMITTER_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_COMMITTER_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
description: |
  Read-only repository audit. Finds 5-7 problems, scores each 1-10, files a single issue
  with all findings listed and the top 3 refined as actionable user stories. The issue is
  labelled `audit` + `bug` + `refine`, so Refine sizes it and splits a multi-defect report
  into one estimated issue per finding rather than one pull request that has to fix them all. Replaces .loops/recipes/guardrails-audit-loop.yaml.

  Router-only worker: triggered exclusively via workflow_call from work-router.yml.
  Contract input: trigger-kind(scheduled|manual).
  The router owns the weekly Monday schedule and manual dispatch.

  The `skip-if-match` below is backpressure, so the audit stops filing reports while three
  are still unactioned. A report nobody touched for `limits.staleAuditDays` is labelled
  `labels.staleAudit` by audit-close and stops holding a slot (feature 009 FR-020).

name: "Agent: Audit"

# Shared: network policy only. This workflow owns its Safe Outputs and OpenCode configuration.
# permissions, engine, model and runs-on cannot be shared , see shared/loop-defaults.md.
imports:
  - github/gh-aw/.github/workflows/shared/opencode.md@v1.3.1
  - shared/loop-defaults.md
  - shared/runner-setup.md
  - shared/opencode-ci.md
  - shared/stack-node-pnpm.md

on:
  workflow_call:
    inputs:
      trigger-kind:
        description: "Audit trigger: scheduled or manual"
        required: false
        type: string
        default: manual

  # Rung 1. Do not pile reports on top of unactioned reports. A stale one no longer counts.
  skip-if-match:
    query: "is:issue is:open label:audit -label:stale-audit"
    max: 3

runs-on: ubuntu-24.04
runs-on-slim: ubuntu-24.04

engine:
  # No `concurrency:` here, deliberately (007 T172): the compiler's default, one group for the
  # workflow, is the shape this worker wants. One audit runs at a time in a repository, which the
  # router's `audit` group says too; the per-subject groups of implement and the others exist
  # because those run once per issue or pull request, and this does not.
  id: opencode
  version: "2.0.26"
  env:
    # The gateway's endpoint, and only where there is a gateway. Under an engine that calls
    # its own host the whole block goes, this comment with it: a variable naming a gateway
    # that is not there configures nothing and reads as though it does (FR-076).
    OPENAI_BASE_URL: https://api.anthropic.com/v1

model: openai/claude-sonnet-5

max-turns: 300
max-turn-cache-misses: 3000
max-ai-credits: 5000

permissions: read-all

steps:
  - name: List what is already tracked
    uses: ./.github/actions/forge/list-open-issues
    with:
      token: ${{ github.token }}
      repo: ${{ github.repository }}

jobs:
  conclude:
    needs: [activation, agent, safe_outputs]
    if: >
      needs.agent.result == 'success' &&
      needs.safe_outputs.result == 'success' &&
      needs.safe_outputs.outputs.process_safe_outputs_processed_count != '0'
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      issues: write
    steps:
      - name: Checkout workflow actions
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - name: Create bot token
        id: app-token
        uses: actions/create-github-app-token@bcd2ba49218906704ab6c1aa796996da409d3eb1 # v3.2.0
        with:
          client-id: ${{ secrets.BOT_APP_ID }}
          private-key: ${{ secrets.BOT_PRIVATE_KEY }}
          owner: ${{ github.repository_owner }}
          repositories: ${{ github.event.repository.name }}
          permission-contents: write
          permission-issues: write
          permission-pull-requests: write
          permission-actions: write
          permission-workflows: write
      # No apply-agent-output here. The safe_outputs job already created the issue and
      # exposes its number; calling the action with create-issues would file a second copy
      # of the same report. It was only needed while staged: true suppressed the native
      # write, and staged is gone.
      - name: Apply audit labels to created issues
        if: needs.safe_outputs.outputs.created_issue_number != ''
        uses: ./.github/actions/forge/add-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.safe_outputs.outputs.created_issue_number }}
          labels: |
            audit
            bug
            refine
      # The same measure refine's guard reads (FR-019). An oversize report is still filed --
      # its findings are not thrown away -- and refine, which it goes to next, must split it.
      - name: Measure the filed report
        id: size
        if: needs.safe_outputs.outputs.created_issue_number != ''
        uses: ./.github/actions/refine/measure-issue-size
        with:
          token: ${{ github.token }}
          issue-number: ${{ needs.safe_outputs.outputs.created_issue_number }}
          max-bytes: ${{ env.ISSUE_MAX_BYTES }}
          max-work-units: ${{ env.ISSUE_MAX_WORK_UNITS }}
      - name: Say an oversize report goes to refine to be split
        if: steps.size.outputs.oversize == 'true'
        env:
          REASON: ${{ steps.size.outputs.reason }}
        run: echo "::warning::The audit report is over the size limit (${REASON}); refine must split it."
      - name: Record the outcome
        if: always()
        uses: ./.github/actions/outcome/record-outcome
        with:
          outcome: ${{ steps.app-token.outcome == 'failure' && 'failed' || job.status == 'success' && 'acted' || 'failed' }}
          reason: ${{ steps.app-token.outcome == 'failure' && 'credential-refused' || job.status == 'success' && 'acted' || 'invalid-input' }}
          route: audit
          subject: '-'
          detail: "${{ steps.app-token.outcome == 'failure' && 'The App token step failed: the App is not installed on this repository, or its ID or private-key secret is missing or wrong, so nothing after it ran.' || job.status == 'success' && 'The audit ran and its findings are on the audit issue.' || 'The audit conclusion did not finish; the step log says where it stopped.' }}"

# Each run's OpenTelemetry GenAI spans -- duration, tokens, model, outcome; never prompt or
# response content -- go to the profile's OTLP endpoint (feature 007 X14, FR-074).
safe-outputs:
  # A failed run is already a red run. An issue per failure buries the real backlog
  # under noise nobody closes.
  report-failure-as-issue: false
  threat-detection: false
  create-issue:
    max: 1

timeout-minutes: 45
---

1. Call skill("${{ env.REPO_AUDIT_SKILL }}"), then run `/${{ env.REPO_AUDIT_COMMAND }}` as a read-only audit of this
   repository. Do not modify any file, do not commit, and do not push.

   The agent kit's skills are files at `.agents/skills/<name>/SKILL.md` and its commands at
   `.agents/commands/<name>.md`. Where your tools have no skill or command by that name, read
   that file and follow it; it is the same instruction. Do not stop or search for it elsewhere.

  2. Apply repository documentation and established conventions while auditing. Focus on
     concrete defects and avoid recommendations that weaken security, tests, or checks.
     Adhere to ${{ env.REPO_RULES }}.

    From the audit report, find **5 to 7 problems**. For each finding, verify it meets ALL
   of these criteria before keeping it:
   - A specific, reproducible problem in a specific file or component.
   - Has real impact: security risk, data loss, crash, or broken functionality.
   - Something a developer could pick up and fix without further investigation.
   Discard anything vague, stylistic, theoretical, or nice-to-have. If you cannot find 5 that
   meet this bar, file as many as you can. If you find zero, call `noop` and stop , that is a
   good result.

3. **Score each surviving finding from 1 to 10**, based on:
   | Factor | Weight |
   |---|---|
   | Severity (how bad is the impact?) | high |
   | Likelihood (how often does it trigger?) | medium |
   | Blast radius (how many users/components affected?) | medium |
   | Ease of fix (can it be fixed in one PR?) | low bonus |

   Write the score next to each finding in your reasoning.

4. Read `/tmp/gh-aw/agent/open-issues.json`, which lists every open issue with its title and
   labels. Discard any finding already tracked there. Exact-title duplicates are rejected for
   you; your job is the ones worded differently that mean the same thing.

   Open issues only cover what is still open, so a finding reported weeks ago and closed
   without a fix, or deliberately rejected, would come back every single run. Before scoring,
   call `memory_smart_search` for prior audits of this repository and drop any finding that
   was already reported and consciously not acted on. After you have decided what to file,
   call `memory_save` once with a compact record of this audit: the date, each finding's file
   and one-line description, and its disposition (filed, already tracked, or previously
   rejected). Keep it short; it is read by the next audit, not by a person.

   A finding you have reported before and that is genuinely still broken IS worth filing
   again. What this prevents is re-filing something the team looked at and chose to live
   with, which is the noise that makes an audit backlog get ignored.

5. Call `create_issue` **once** with title "Audit: <date>". Do NOT specify labels , the
   conclude job will apply them. The body MUST have two sections:

   **Section 1 , All findings:** A numbered list of every finding (5-7) with its score,
   file path, and a one-line description. Order by score descending.

   The report has a size limit: at most ${{ env.ISSUE_MAX_WORK_UNITS }} findings and
   ${{ env.ISSUE_MAX_BYTES }} bytes, where 0 means no limit. When a limit is set, keep the
   highest-scored findings that fit and drop the rest; never pad a finding to reach five.

   **Section 2 , Top 3 to implement:** Call skill("${{ env.PLAN_STORY_SKILL }}") and refine the top 3
   findings by score into user stories in Mike Cohn's As a / I want to / so that format
   with Given/When/Then acceptance criteria, edge cases, and likely files to change. Mark
   this section clearly with a heading like `## Top 3 , To Implement`.

   The issue you file goes to Refine, not straight to implementation. Refine sizes it and,
   because a report of several unrelated defects across different files is exactly the shape
   that does not land as one pull request, splits it into one properly estimated issue per
   finding. Write each finding so it survives that split: self-contained, naming its own
   files and its own acceptance criteria, never "as above" or "same as finding 2".

6. If nothing met the bar, call `noop` and stop. Filing nothing is the right outcome when
   the codebase is clean.

## Diagram

```mermaid
flowchart TD
    auditStart("Work Router<br/>audit route<br/>(Mondays or dispatch)") --> auditBackpressure
    auditBackpressure["Backpressure (rung 1)<br/>Fewer than 3 open reports not stale?"] -->|✓| auditTracked
    auditBackpressure -.->|✗| auditIdle
    auditTracked("Tracked (rung 3)<br/>Open issue titles to disk") --> auditRun
    auditRun("Audit<br/>/${{ env.REPO_AUDIT_COMMAND }}, read-only") -->|✓| auditTriage
    auditRun -.->|✗| auditFail
    auditTriage["Triage<br/>Find 5-7 problems, score 1-10, dedupe"] -->|✓| auditPropose
    auditTriage -.->|nothing found| auditQuiet
    auditPropose("Propose<br/>Single issue: all findings + top 3 refined") -->|✓| auditReport
    auditPropose -.->|✗| auditFail
    auditReport(("Conclude<br/>audit+bug+refine on single issue<br/>Refine sizes and splits it"))
    auditQuiet(("Quiet<br/>Nothing actionable, nothing proposed"))
    auditIdle(("Idle<br/>Reports still awaiting action"))
    auditFail(("Fail<br/>Audit or proposal failed"))
    classDef start fill:#ffffff,stroke:#172033,stroke-width:2px,color:#172033
    classDef action fill:#eef0ff,stroke:#554cff,stroke-width:2px,color:#172033
    classDef decision fill:#fff8e8,stroke:#c75b00,stroke-width:2px,color:#172033
    classDef idle fill:#202c40,stroke:#738198,stroke-width:2px,color:#ffffff
    classDef failure fill:#fff0f0,stroke:#ef2929,stroke-width:2px,color:#8b1a2a
    classDef success fill:#e8f8ec,stroke:#18883c,stroke-width:2px,color:#145a32
    class auditStart start
    class auditTracked,auditRun,auditPropose action
    class auditBackpressure,auditTriage decision
    class auditQuiet,auditIdle idle
    class auditFail failure
    class auditReport success
```
