---
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/workflows/agent-apply-review.md. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
env:
  # Printed by the prompt as the verification block. Consumers set their own commands.
  VERIFY_COMMANDS: "pnpm install --frozen-lockfile && pnpm run build && pnpm run test"
  REPO_RULES: "Install with the lockfile frozen; an install that resolves a different tree is not reproducing the change under review. Run scripts through pnpm rather than npx, or a second package manager's lockfile appears in the diff."
  VERIFY_COMMANDS_SCOPED: "pnpm run lint"
  LINT_FIX_COMMAND: "pnpm run lint --fix"
  REPO_VERIFY_COMMAND: repo-verify
  WORKING_LABEL: bot-working
  REVIEW_LABEL: review
  PR_PENDING_LABEL: pr-pending
  REVIEW_MARKER: "<!-- agent-apply-review -->"
  # The merge gate's own change request, under `gate.mode: review`: the one review by a bot this
  # worker answers (feature 007 X08, FR-024). The gate writes the same marker.
  GATE_REVIEW_MARKER: "<!-- agent-merge-gate-review -->"
  INCOMPLETE_COMMENT: "Automated review feedback ended without an outcome. The issue remains for a retry."
  ISSUE_CONTEXT_PATH: /tmp/gh-aw/agent/issue-context.json
  GH_AW_ALLOWED_BOTS: "personalcorpacc-agentic-loop[bot],github-actions[bot]"
  GIT_AUTHOR_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_AUTHOR_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
  GIT_COMMITTER_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_COMMITTER_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
description: |
  Applies reviewer feedback to an open pull request the bot authored, then pushes the fixes to
  the same branch. Called by the Work Router; does not trigger on public events.

  `target: triggering` is enough for the push here, so unlike the merge gate this needs no
  wildcard fetch: the event is the pull request and gh-aw has already checked out its head.

name: "Agent: Apply Review"

# Router-only worker. The Work Router owns triggers, classification, and rung 1-2 checks.
# This workflow receives the classified inputs and runs rung 3+.
imports:
  - github/gh-aw/.github/workflows/shared/opencode.md@v1.3.1
  - shared/loop-defaults.md
  - shared/runner-setup.md
  - shared/opencode-ci.md
  - shared/stack-node-pnpm.md

on:
  workflow_call:
    inputs:
      pr-number:
        description: Pull request number to apply review feedback on.
        required: true
        type: string
      linked-issue:
        description: Issue number the pull request closes. May be empty.
        required: false
        type: string

# Rung 4. Router has classified the event; this job validates PR ownership and checks for
# substantive feedback. A custom job, not `on.steps`, because the prompt needs these values.
jobs:
  subject:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      issues: read
      pull-requests: read
    outputs:
      found: ${{ steps.subject.outputs.found }}
      pr: ${{ steps.subject.outputs.pr }}
      issue: ${{ steps.subject.outputs.issue }}
      unresolved: ${{ steps.subject.outputs.unresolved }}
      threads: ${{ steps.subject.outputs.threads }}
    steps:
      # First, so the issue can be resolved the one way the loop knows: the App's recorded
      # linkage. The pull request body carries no closing keyword by design (FR-030), so a
      # dispatched apply-review with no linked issue resolved none, the reserve job skipped,
      # and the agent never ran -- silently (incident I-48).
      - name: Check out the actions this job uses
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
          sparse-checkout: |
            .github/actions/outcome/record-outcome
            .github/actions/tracking/resolve-pr-issue
            .github/actions/review/confirm-review-subject
      - name: Resolve the issue this pull request belongs to
        id: resolve
        uses: ./.github/actions/tracking/resolve-pr-issue
        with:
          token: ${{ github.token }}
          pr-number: ${{ inputs.pr-number }}
          repo: ${{ github.repository }}
      - name: Confirm this is our pull request and the feedback is substantive
        id: subject
        env:
          GH_TOKEN: ${{ github.token }}
          REPO: ${{ github.repository }}
          PR: ${{ inputs.pr-number }}
          LINKED_ISSUE: ${{ inputs.linked-issue }}
          RESOLVED_ISSUE: ${{ steps.resolve.outputs.issue }}
          GATE_REVIEW_MARKER: ${{ env.GATE_REVIEW_MARKER }}
        run: bash ./.github/actions/review/confirm-review-subject/confirm-review-subject.sh
      - name: Record the outcome
        if: always()
        uses: ./.github/actions/outcome/record-outcome
        with:
          outcome: ${{ steps.subject.outputs.found == 'true' && 'acted' || 'no-action' }}
          reason: ${{ steps.subject.outputs.found == 'true' && 'clear-to-proceed' || 'no-eligible-change' }}
          route: apply-review
          subject: ${{ steps.subject.outputs.pr && format('#{0}', steps.subject.outputs.pr) || '-' }}
          detail: "${{ steps.subject.outputs.found == 'true' && 'This pull request belongs to the loop and the feedback is substantive, so the review may be applied.' || 'Nothing to apply: the pull request was not opened by this loop, or has no substantive unresolved feedback.' }}"

  reserve:
    needs: subject
    if: needs.subject.outputs.found == 'true' && needs.subject.outputs.issue != ''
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
      # One step claims the linked issue (deep review R5). The working label goes on with the App's
      # token here, as it always has, unlike the other workers: on an issue that carries the
      # implement label its event routes to implement, whose eligibility then finds this pull
      # request and stops. Kept as it was by a change that only moves the steps.
      - name: Reserve the linked issue
        uses: ./.github/actions/forge/reserve-issue
        with:
          token: ${{ steps.app-token.outputs.token }}
          working-token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          working-label: ${{ env.WORKING_LABEL }}
          review-label: ${{ env.REVIEW_LABEL }}
  validate_output:
    needs: [activation, subject, agent, safe_outputs]
    # Staged, safe_outputs writes nothing, and a red one can be gh-aw refusing a comment whose
    # depends_on names the push it only previewed (evals #58, 01/12/2026): the push this job
    # validates and conclude applies was never refused. Skipped or cancelled still stops it.
    if: always() && needs.agent.result == 'success' && (needs.safe_outputs.result == 'success' || needs.safe_outputs.result == 'failure')
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      pull-requests: read
    outputs:
      valid: ${{ steps.validate.outputs.valid }}
      outcome: ${{ steps.validate.outputs.outcome }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - id: output
        uses: ./.github/actions/safe-outputs/download-agent-output
        with:
          artifact-name: ${{ needs.activation.outputs.artifact_prefix }}agent
      - name: Write the threads the run began with
        # Read before the agent ran, by the subject job. Asking the forge again here returns
        # the threads as the agent's own push left them -- outdated, therefore excluded,
        # therefore an empty expected set that nothing the agent reported can match. The
        # route failed this way on its first real run (T245).
        env:
          THREADS: ${{ needs.subject.outputs.threads }}
        run: |
          set -euo pipefail
          printf '%s' "${THREADS:-[]}" > /tmp/review-threads.json
          jq -e 'type == "array"' /tmp/review-threads.json >/dev/null
      - id: validate
        uses: ./.github/actions/outcome/validate-review-output
        with:
          output-file: ${{ steps.output.outputs.output-file }}
          pr-number: ${{ needs.subject.outputs.pr }}
          review-threads-file: /tmp/review-threads.json
  conclude:
    needs: [activation, subject, agent, safe_outputs, validate_output]
    if: >
      always() &&
      needs.subject.result == 'success' &&
      needs.agent.result == 'success' &&
      (needs.safe_outputs.result == 'success' || needs.safe_outputs.result == 'failure') &&
      needs.validate_output.outputs.valid == 'true'
    runs-on: ubuntu-24.04
    permissions:
      contents: write
      issues: write
      pull-requests: write
    steps:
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
      - name: Checkout repository
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          token: ${{ steps.app-token.outputs.token }}
          fetch-depth: 0
      - name: Apply agent output
        id: apply
        uses: ./.github/actions/safe-outputs/apply-agent-output
        with:
          artifact-name: ${{ needs.activation.outputs.artifact_prefix }}agent
          token: ${{ steps.app-token.outputs.token }}
          push-to-branch: 'true'
          pr-number: ${{ needs.subject.outputs.pr }}
      - name: Release implemented review
        if: needs.validate_output.outputs.outcome == 'implemented'
        uses: ./.github/actions/forge/remove-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          labels: ${{ env.WORKING_LABEL }}
      # A standing change request holds the gate until its author looks again, and nothing
      # told them to: a served repository's #329 waited two hours after a correct fix (FR-121).
      - name: Ask for a re-review
        if: needs.validate_output.outputs.outcome == 'implemented'
        continue-on-error: true
        env:
          GH_TOKEN: ${{ steps.app-token.outputs.token }}
          REPO: ${{ github.repository }}
          PR: ${{ needs.subject.outputs.pr }}
        run: bash ./.github/actions/review/ask-for-re-review/ask-for-re-review.sh
      - name: Flag review outcome
        if: needs.validate_output.outputs.outcome != 'implemented'
        uses: ./.github/actions/forge/add-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          labels: ${{ env.REVIEW_LABEL }}
      - name: Release review outcome
        if: needs.validate_output.outputs.outcome != 'implemented'
        uses: ./.github/actions/forge/remove-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          labels: ${{ env.WORKING_LABEL }}
      # An apply that fails (its push refused: the branch moved under the run) skipped every
      # release above, and `incomplete` does not run for a valid output, so the issue kept
      # bot-working with no run behind it. The belt's sweep keeps a reservation while its pull
      # request is open, and reads open issues only, so nothing cleared it: evals #60 and #64,
      # both closed by then, carried it for two days (01/12/2026). Hand the issue back instead.
      - name: Flag a change that could not be applied
        if: always() && steps.apply.outcome == 'failure'
        uses: ./.github/actions/forge/add-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          labels: ${{ env.REVIEW_LABEL }}
      - name: Release the issue when the change could not be applied
        if: always() && steps.apply.outcome == 'failure'
        uses: ./.github/actions/forge/remove-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          labels: ${{ env.WORKING_LABEL }}
      # The checkout above takes the App token, so a refused token skipped it and left this job
      # without the outcome action that says so (T194).
      - name: Check out the outcome action when the token was refused
        if: always() && steps.app-token.outcome == 'failure'
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
          sparse-checkout: .github/actions/outcome/record-outcome
      - name: Record the outcome
        if: always()
        uses: ./.github/actions/outcome/record-outcome
        with:
          outcome: ${{ steps.app-token.outcome == 'failure' && 'failed' || steps.apply.outcome == 'failure' && 'handed-to-human' || needs.validate_output.outputs.outcome == 'implemented' && 'acted' || 'handed-to-human' }}
          reason: ${{ steps.app-token.outcome == 'failure' && 'credential-refused' || steps.apply.outcome == 'failure' && 'review-requested' || needs.validate_output.outputs.outcome == 'implemented' && 'acted' || 'review-requested' }}
          route: apply-review
          subject: ${{ needs.subject.outputs.pr && format('#{0}', needs.subject.outputs.pr) || '-' }}
          detail: "${{ steps.app-token.outcome == 'failure' && 'The App token step failed: the App is not installed on this repository, or its ID or private-key secret is missing or wrong, so nothing after it ran.' || steps.apply.outcome == 'failure' && 'The change could not be applied to the pull request branch (the apply step says why); the issue carries the review label.' || needs.validate_output.outputs.outcome == 'implemented' && 'The review feedback was applied to the pull request branch.' || 'The feedback was not applied; the issue carries the review label and the reason.' }}"
  incomplete:
    needs: [activation, subject, agent, safe_outputs, validate_output]
    if: >
      always() &&
      needs.subject.outputs.found == 'true' &&
      (needs.agent.result != 'success' || (needs.safe_outputs.result != 'success' && needs.safe_outputs.result != 'failure') || needs.validate_output.outputs.valid != 'true')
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
      - name: Release the issue
        uses: ./.github/actions/forge/remove-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          labels: ${{ env.WORKING_LABEL }}
      - name: Flag for human review
        uses: ./.github/actions/forge/add-issue-labels
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          labels: ${{ env.REVIEW_LABEL }}
      - name: Report missing review feedback outcome
        uses: ./.github/actions/forge/create-issue-comment
        with:
          token: ${{ steps.app-token.outputs.token }}
          issue-number: ${{ needs.subject.outputs.issue }}
          body: |
            ${{ env.REVIEW_MARKER }}
            ${{ env.INCOMPLETE_COMMENT }}
            ${{ needs.activation.outputs.daily_ai_credits_exceeded == 'true' && format('The agent did not start: this repository has used its daily AI-credit allowance ({0} of {1}; the `GH_AW_DEFAULT_MAX_DAILY_AI_CREDITS` repository variable sets it). Work resumes once the day''s usage is back under it; raise the variable to allow more.', needs.activation.outputs.daily_ai_credits_total, needs.activation.outputs.daily_ai_credits_threshold) || '' }}
            [View this workflow run](${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }})

if: needs.subject.outputs.found == 'true'

runs-on: ubuntu-24.04
runs-on-slim: ubuntu-24.04

engine:
  id: opencode
  version: "2.0.26"
  # The agent job's own concurrency group, per pull request. The compiler's default is one group per
  # workflow, which serialised this worker across the whole repository whatever the router
  # allowed; the router's caller job owns the real limit (review WF-06).
  concurrency:
    group: "gh-aw-apply-review-${{ inputs.pr-number }}"
    cancel-in-progress: false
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

# Rung 3. A reviewer often makes one point across several comments, so the agent needs the
# whole conversation, not just the one that triggered it. Fetching all of it is deterministic.
steps:
  - name: Load the issue context
    uses: ./.github/actions/forge/load-issue-context
    with:
      token: ${{ github.token }}
      issue-number: ${{ needs.subject.outputs.issue }}
      output-path: ${{ env.ISSUE_CONTEXT_PATH }}
  # Under an engine with a stop hook the session cannot finish while the verify command fails;
  # it is refused three times at most, then may end, and the gate still checks CI (feature 007
  # X10, FR-026). The settings file is the engine's; the hook is a managed script.
  - name: Fetch the whole review conversation and the diff
    env:
      GH_TOKEN: ${{ github.token }}
      REPO: ${{ github.repository }}
      PR: ${{ inputs.pr-number }}
      THREADS: ${{ needs.subject.outputs.threads }}
    run: bash ./.github/actions/review/fetch-review-context/fetch-review-context.sh

# Each run's OpenTelemetry GenAI spans -- duration, tokens, model, outcome; never prompt or
# response content -- go to the profile's OTLP endpoint (feature 007 X14, FR-074).
safe-outputs:
  # Staged, as the merge gate is: the conclude job applies the push and the comment with the
  # App token. Unstaged, gh-aw applied them itself with the workflow token -- a push by
  # github-actions[bot], whose CI run waits for an approval no event asks the router for (incident I-49) -- and conclude then posted the same comment a second time.
  staged: true
  # A failed run is already a red run. An issue per failure buries the real backlog
  # under noise nobody closes.
  report-failure-as-issue: false
  threat-detection: false
  # target "*" because these workers are dispatched, not triggered by the pull request:
  # the default "triggering" target has no pull request in context and rejects the push
  # with "requires pull request context", so the agent's fix is computed and discarded.
  push-to-pull-request-branch:
    target: "*"
    # Its own signed-commits default, separate from create-pull-request's. It pushes onto
    # the pull request's own branch, so there is no base-rewrite hazard here; both paths
    # say so rather than one (FR-052).
    signed-commits: false
    # A rejected push must be a red run. The framework's default opens a *new*
    # pull request instead and succeeds, so the fix lands somewhere nobody is
    # looking and the gate never sees it (FR-052).
    fallback-as-pull-request: false
    # The pre-flight needs an administration scope no installation here has,
    # so it can only warn, and a warning on every run trains people to ignore
    # the log. Protection is enforced by the forge at push time regardless.
    check-branch-protection: false
    # gh-aw diffs the push against the old pull request head, so merging the target branch in
    # to resolve a conflict reads as the agent editing every protected file the target has
    # changed since: PR #319 (incident I-50) was refused for README.md, package.json
    # and pnpm-lock.yaml that were already on dev, and ended without an outcome. The rule that
    # matters is the merge gate's protected_changes job, which compares the pull request with
    # its base as it is now and hands any protected file to a person. As in the gate (FR-120).
    protected-files: allowed
  add-comment:
    target: "*"


timeout-minutes: 45
---

1. You are applying review feedback to pull request
   **#${{ needs.subject.outputs.pr }}**, which has
   **${{ needs.subject.outputs.unresolved }}** unresolved item(s): review threads, and at most
   one change request written as a review body.

   It has already been confirmed that this pull request is open, that we authored it, and that
   the reviewer has write access. Do not re-check any of that.

2. Read `${{ env.ISSUE_CONTEXT_PATH }}`. It contains the issue body and discussion this pull
   request closes. The acceptance criteria there define what the implementation must still
   satisfy after the feedback is applied.

3. Read the whole conversation, not just the comment that triggered you. It is already on disk:

   - `/tmp/gh-aw/agent/review-threads.json` , every thread with its resolved and outdated state
   - `/tmp/gh-aw/agent/change-requests.json` , a change request written as a review body, with
     no thread of its own; empty when there is none
   - `/tmp/gh-aw/agent/review-comments.json` , every inline comment with its file and line
   - `/tmp/gh-aw/agent/conversation.json` , every conversation comment
   - `/tmp/gh-aw/agent/diff.patch` , the current diff

   A reviewer often makes one point across several comments. Applying them one at a time
   produces contradictory commits, so read everything before changing anything.

4. Work out which items are genuinely actionable and still outstanding. Skip anything already
   addressed by a later commit, anything a bot wrote, anything from the pull request author,
   and anything that is a question rather than a request. One bot's request is not skipped: the
   merge gate's change request, whose body starts with `${{ env.GATE_REVIEW_MARKER }}`. Answer it
   as you would a person's: address every `[blocker]` and `[major]` finding it lists, and a
   `[minor]` one only where it is trivial and safe. Where it says the branch conflicts with its
   base, merge the base branch it names into this branch and resolve every conflict; never
   rebase, because the push is fast-forward only. You must account for every unresolved
   human review thread by its `PRRT_...` ID, and for the change request in
   `change-requests.json`, if there is one, by its `PRR_...` ID. Do not claim feedback was implemented when no branch
   change is needed: that requires reviewer confirmation.

 5. Load only skills required by the feedback, then apply it. Make only changes the feedback
    justifies: a review comment is not licence for unrelated refactoring. Never read outside this
     repository root. Follow repository documentation and established conventions. Keep changes
     focused, protect secrets, and do not modify generated files unless the feedback requires it.
     Adhere to ${{ env.REPO_RULES }}.

6. Run the repository verification commands below. The issue context at
   `${{ env.ISSUE_CONTEXT_PATH }}` defines acceptance criteria the fix must satisfy. If a check
   fails, fix what you broke and run it again. Do not push a branch that does not pass.

   **Scoped verification.** This runner has limited memory, and a whole-repo lint or build
   can be killed mid-run. Scope verification to the files you actually changed first, and
   only escalate to the full suite when the scoped run passes and you are still unsure:
   - Lint: the scoped lint command is `${{ env.VERIFY_COMMANDS_SCOPED }}`. When it is empty
     there is none, and the full suite below is the check. Where the tool accepts file
     paths, pass the changed ones; never lint the whole repository.
   - Build: prefer building only the module or package containing the changed files; use
     the full build only when the change crosses module or package boundaries.
   - Tests: run the tests covering the changed files; run the full suite only when
     the change is cross-cutting.

    ```
    ${{ env.VERIFY_COMMANDS }}
    ```

7. Before pushing, run the lint fix command `${{ env.LINT_FIX_COMMAND }}` to auto-format.
   When it is empty there is none: fix formatting manually. Never push code with lint errors.

8. Select one review outcome.

   - **implemented**: You made the requested change, verification passed, and you will propose
     exactly one `push_to_pull_request_branch`.
   - **already-satisfied**: The current branch already satisfies the request. Do not push; the
     reviewer must confirm this assessment.
   - **needs-human**: The feedback is ambiguous, unsafe, or cannot be applied. Do not push.

9. Emit exactly one `add_comment` on PR `${{ needs.subject.outputs.pr }}`. Include every
   unresolved human review thread ID, and the change request's `PRR_...` ID if there is one,
   with an explanation for each, then exactly one line:
   `**Review outcome:** implemented`, `**Review outcome:** already-satisfied`, or
   `**Review outcome:** needs-human`.

9. Do not merge, close, or change labels. The workflow validates your outcome and owns those
   state transitions.

10. Ignore the `## Diagram` section below. It is documentation for humans and contains no
    instructions for you.

## Diagram

```mermaid
flowchart TD
    fbStart("Work Router<br/>apply-review route<br/>(review on bot PR)") --> fbSubject
    fbSubject["Subject (rung 4)<br/>Our open PR? Substantive review?"] -->|✓| fbFacts
    fbSubject -.->|✗| fbIdle
    fbFacts("Facts (rung 3)<br/>Threads, comments, diff to disk") --> fbTriage
    fbTriage["Triage<br/>Anything actionable and outstanding?"] -->|✓| fbReserve
    fbTriage -.->|nothing| fbIdle
    fbReserve("Reserve<br/>Propose bot-working on the issue") -->|✓| fbApply
    fbApply("Apply<br/>Only what the feedback justifies") -->|✓| fbVerify
    fbApply -.->|✗| fbFail
    fbVerify["Verify<br/>/${{ env.REPO_VERIFY_COMMAND }} passes?<br/>↻"] -->|✓| fbPush
    fbVerify -.->|✗| fbApply
    fbPush(("Pushed<br/>Same branch, bot-working removed"))
    fbIdle(("Idle<br/>Not ours, or nothing to do"))
    fbFail(("Fail<br/>review added, bot-working removed"))

    classDef start fill:#ffffff,stroke:#172033,stroke-width:2px,color:#172033
    classDef action fill:#eef0ff,stroke:#554cff,stroke-width:2px,color:#172033
    classDef decision fill:#fff8e8,stroke:#c75b00,stroke-width:2px,color:#172033
    classDef idle fill:#202c40,stroke:#738198,stroke-width:2px,color:#ffffff
    classDef failure fill:#fff0f0,stroke:#ef2929,stroke-width:2px,color:#8b1a1a
    classDef success fill:#e8f8ec,stroke:#18883c,stroke-width:2px,color:#145a32
    class fbStart start
    class fbFacts,fbReserve,fbApply action
    class fbSubject,fbTriage,fbVerify decision
    class fbIdle idle
    class fbFail failure
    class fbPush success
```
