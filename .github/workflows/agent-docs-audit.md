---
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/workflows/agent-docs-audit.md. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
env:
  REPO_RULES: "Install with the lockfile frozen; an install that resolves a different tree is not reproducing the change under review. Run scripts through pnpm rather than npx, or a second package manager's lockfile appears in the diff."
  PLAN_STORY_SKILL: plan-story
  DOC_DRIFT_PATH: /tmp/gh-aw/agent/doc-drift.json
  DOCS_AUDIT_LABEL: docs-audit
  ISSUE_MAX_BYTES: "0"
  ISSUE_MAX_WORK_UNITS: "0"
  REFINE_LABEL: refine
  REVIEW_LABEL: review
  GIT_AUTHOR_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_AUTHOR_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
  GIT_COMMITTER_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_COMMITTER_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
description: |
  Read-only documentation audit (feature 009 FR-028). A deterministic scan
  (collect-doc-drift) lists the relative links whose target is gone and the backticked
  repository paths that no longer exist before the agent starts; the agent confirms them and
  looks for documentation the code has moved past. It files one report, with its top stories,
  only when something is stale, and nothing otherwise. The report is labelled `docs-audit` +
  `documentation` + the refine label, so Refine sizes it and splits it; a report over the size
  limits goes to a person instead.

  Router-only worker: triggered exclusively via workflow_call from work-router.yml.
  Contract input: trigger-kind(scheduled|manual).
  No schedule: the belt starts it once the last documentation report and the last
  documentation audit are both older than `docsAudit.everyDays` (0, the default, is off), and
  a person may start it from the router's dispatch.

  The `skip-if-match` below is backpressure: no second report while one is still open.

name: "Agent: Docs Audit"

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
        description: "Docs audit trigger: scheduled (the belt) or manual"
        required: false
        type: string
        default: manual

  # Rung 1. One open documentation report at a time.
  skip-if-match:
    query: "is:issue is:open label:docs-audit"
    max: 1

runs-on: ubuntu-24.04
runs-on-slim: ubuntu-24.04

engine:
  # No `concurrency:` here, deliberately (007 T172): the compiler's default, one group for the
  # workflow, is the shape this worker wants. One documentation audit runs at a time in a
  # repository, which the router's `docs-audit` group says too; the per-subject groups of
  # implement and the others exist because those run once per issue or pull request.
  id: opencode
  version: "2.0.26"
  env:
    # The gateway's endpoint, and only where there is a gateway (FR-076).
    OPENAI_BASE_URL: https://api.anthropic.com/v1

model: openai/claude-sonnet-5

max-turns: 200
max-turn-cache-misses: 3000
max-ai-credits: 3000

permissions: read-all

steps:
  # Rung 3. The facts a script can decide, on disk before the agent starts.
  - name: Collect documentation drift
    uses: ./.github/actions/audit/collect-doc-drift
    with:
      output-path: /tmp/gh-aw/agent/doc-drift.json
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
      # Refine splits a report it can hold; one over the limits goes to a person rather than
      # into a refine pass that cannot finish it.
      - name: Size the report
        id: size
        if: needs.safe_outputs.outputs.created_issue_number != ''
        # The one size measure refine and the audit use (feature 009 FR-019); 0 limits are off.
        uses: ./.github/actions/refine/measure-issue-size
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.safe_outputs.outputs.created_issue_number }}
          max-bytes: ${{ env.ISSUE_MAX_BYTES }}
          max-work-units: ${{ env.ISSUE_MAX_WORK_UNITS }}
      - name: Apply documentation report labels
        if: needs.safe_outputs.outputs.created_issue_number != ''
        uses: ./.github/actions/forge/add-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.safe_outputs.outputs.created_issue_number }}
          labels: |
            ${{ env.DOCS_AUDIT_LABEL }}
            documentation
            ${{ steps.size.outputs.oversize == 'true' && env.REVIEW_LABEL || env.REFINE_LABEL }}
      - name: Record the outcome
        if: always()
        uses: ./.github/actions/outcome/record-outcome
        with:
          outcome: ${{ steps.app-token.outcome == 'failure' && 'failed' || job.status != 'success' && 'failed' || steps.size.outputs.oversize == 'true' && 'handed-to-human' || 'acted' }}
          reason: ${{ steps.app-token.outcome == 'failure' && 'credential-refused' || job.status != 'success' && 'invalid-input' || steps.size.outputs.oversize == 'true' && 'review-requested' || 'acted' }}
          route: docs-audit
          subject: ${{ needs.safe_outputs.outputs.created_issue_number && format('#{0}', needs.safe_outputs.outputs.created_issue_number) || '-' }}
          detail: "${{ steps.app-token.outcome == 'failure' && 'The App token step failed: the App is not installed on this repository, or its ID or private-key secret is missing or wrong, so nothing after it ran.' || job.status != 'success' && 'The documentation audit conclusion did not finish; the step log says where it stopped.' || steps.size.outputs.oversize == 'true' && 'The documentation report is over the size limits, so a person splits it rather than Refine.' || 'The documentation audit found stale documentation and filed one report for Refine.' }}"

  incomplete:
    needs: [activation, agent]
    if: always() && needs.activation.result == 'success' && needs.agent.result != 'success' && needs.agent.result != 'skipped'
    runs-on: ubuntu-24.04
    permissions:
      contents: read
    steps:
      - name: Checkout workflow actions
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
          sparse-checkout: |
            .github/actions/outcome/record-outcome
      # Nothing to release: the audit reserves no issue. The line says the run broke, so the
      # belt's next due check, not a person, is what tries again.
      - name: Record the outcome
        uses: ./.github/actions/outcome/record-outcome
        with:
          outcome: failed
          # The same reason the audit's conclusion writes when it does not finish; the detail
          # and the agent log say which of turns, credits or an error it was.
          reason: invalid-input
          route: docs-audit
          subject: '-'
          detail: "${{ needs.agent.result == 'cancelled' && 'The documentation audit was cancelled before it finished.' || 'The documentation audit agent did not finish (turns, credits or an error); the agent log says which. The next due check starts it again.' }}"

# Each run's OpenTelemetry GenAI spans go to the profile's OTLP endpoint (feature 007 X14, FR-074).
safe-outputs:
  # A failed run is already a red run, and the incomplete job records it.
  report-failure-as-issue: false
  threat-detection: false
  create-issue:
    max: 1

timeout-minutes: 30
---

1. Stop conditions first. This is a read-only audit: do not modify any file, do not commit, and
   do not push. If, after the steps below, nothing in the documentation is stale, call `noop`
   and stop. Filing nothing is the right outcome when the documentation is true.

2. Read `${{ env.DOC_DRIFT_PATH }}`. A script has already scanned every Markdown file in this
   repository and listed `broken_links` (a relative link whose target is not in the tree) and
   `missing_paths` (a backticked repository path that is not in the tree), each with its file and
   line, and the exact totals. Do not re-scan for these; they are facts. For each one, read the
   line it names and decide only whether it is stale documentation or a deliberate mention (an
   example, a path the reader is told to create, a file another tool generates). Keep the stale
   ones.

3. Read the repository's own entry document and the documents it routes to, then compare what
   they say with the code for at most the ten documents most likely to have drifted: commands,
   scripts, settings, environment variables, file layout and behaviour they describe. Keep only a
   finding you can show with the document's line and the file or code that contradicts it.
   Adhere to ${{ env.REPO_RULES }}.

   The agent kit's skills are files at `.agents/skills/<name>/SKILL.md` and its commands at
   `.agents/commands/<name>.md`. Where your tools have no skill or command by the name this
   prompt gives, read that file and follow it; it is the same instruction. Do not stop or search
   for it elsewhere.

4. Read `/tmp/gh-aw/agent/open-issues.json`, which lists every open issue with its title and
   labels. Drop any finding already tracked there.

5. If no finding is left, call `noop` and stop.

6. Otherwise call `create_issue` **once** with the title "Documentation audit: <date>". Do not
   specify labels; the conclude job applies them. The body has two sections:

   **`## Findings`**: a numbered list of every finding, most harmful first, each with the
   document and line, what it says, and what is true instead. Name each scan finding you kept
   from step 2 here too, grouped by document.

   **`## Top stories`**: call skill("${{ env.PLAN_STORY_SKILL }}") and write at most **three**
   stories, one `### ` heading each, for the findings most worth fixing, grouping a document's
   small fixes into one story. Each is a user story in As a / I want to / so that form with
   Given/When/Then acceptance criteria and the files to change, and stands alone: never "as
   above". Refine sizes and splits the report, so keep the whole body under 60,000 bytes; a longer
   report, or more than three stories, goes to a person instead.

7. Ignore the `## Diagram` section below. It is documentation for humans and contains no
   instructions for you.

## Diagram

```mermaid
flowchart TD
    docsStart("Work Router<br/>docs-audit route<br/>(belt when due, or dispatch)") --> docsBackpressure
    docsBackpressure["Backpressure (rung 1)<br/>No open documentation report?"] -->|✓| docsDrift
    docsBackpressure -.->|✗| docsIdle
    docsDrift("Drift scan (rung 3)<br/>Broken links, missing cited paths to disk") --> docsRun
    docsRun("Audit<br/>Confirm the scan, compare documents with the code") -->|✓| docsDecide
    docsRun -.->|✗| docsFail
    docsDecide["Anything stale<br/>and not already tracked?"] -->|✓| docsPropose
    docsDecide -.->|nothing stale| docsQuiet
    docsPropose("Propose<br/>One report: findings + top stories") --> docsSize
    docsSize["Within the size limits?"] -->|✓| docsReport
    docsSize -.->|✗| docsPerson
    docsReport(("Conclude<br/>docs-audit + documentation + refine<br/>Refine sizes and splits it"))
    docsPerson(("Conclude<br/>docs-audit + documentation + review<br/>A person splits it"))
    docsQuiet(("Quiet<br/>Nothing stale, nothing filed"))
    docsIdle(("Idle<br/>A report is still open"))
    docsFail(("Fail<br/>Recorded; the next due check retries"))
    classDef start fill:#ffffff,stroke:#172033,stroke-width:2px,color:#172033
    classDef action fill:#eef0ff,stroke:#554cff,stroke-width:2px,color:#172033
    classDef decision fill:#fff8e8,stroke:#c75b00,stroke-width:2px,color:#172033
    classDef idle fill:#202c40,stroke:#738198,stroke-width:2px,color:#ffffff
    classDef failure fill:#fff0f0,stroke:#ef2929,stroke-width:2px,color:#8b1a2a
    classDef success fill:#e8f8ec,stroke:#18883c,stroke-width:2px,color:#145a32
    class docsStart start
    class docsDrift,docsRun,docsPropose action
    class docsBackpressure,docsDecide,docsSize decision
    class docsQuiet,docsIdle idle
    class docsFail failure
    class docsReport,docsPerson success
```
