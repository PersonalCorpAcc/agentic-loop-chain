---
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/workflows/agent-release.md. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
env:
  GIT_AUTHOR_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_AUTHOR_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
  GIT_COMMITTER_NAME: "personalcorpacc-agentic-loop[bot]"
  GIT_COMMITTER_EMAIL: "personalcorpacc-agentic-loop[bot]@users.noreply.github.com"
  # Where the current version is read from and, except for git-tag, written to:
  # package-manifest, git-tag, python-project or none. Under none nothing is
  # bumped or tagged and the notes go to the step summary (FR-016).
  VERSION_SOURCE: git-tag
description: |
  Generates release notes from the commit log and creates a tagged GitHub Release.
  The agent writes human-readable release notes; every other step (version bump,
  commit, tag, push, release creation) is deterministic.

  Router-only worker: triggered exclusively via workflow_call from work-router.yml.
  Contract input: version-bump(patch|minor|major|auto).

name: "Agent: Release"

imports:
  - github/gh-aw/.github/workflows/shared/opencode.md@v1.3.1
  - shared/loop-defaults.md
  - shared/runner-setup.md
  - shared/opencode-ci.md
  - shared/stack-node-pnpm.md

on:
  workflow_call:
    inputs:
      version-bump:
        description: "Version bump strategy: patch, minor, major, or auto"
        required: false
        type: string
        default: "auto"

runs-on: ubuntu-24.04
runs-on-slim: ubuntu-24.04

engine:
  # No `concurrency:` here, deliberately (007 T172): the compiler's default, one group for the
  # workflow, is the shape this worker wants. A release is one per repository at a time, and the
  # router's caller job has no group of its own, so this default is the only thing keeping two
  # releases from writing one version at once.
  id: opencode
  version: "2.0.26"
  env:
    # The gateway's endpoint, and only where there is a gateway. Under an engine that calls
    # its own host the whole block goes, this comment with it: a variable naming a gateway
    # that is not there configures nothing and reads as though it does (FR-076).
    OPENAI_BASE_URL: https://api.anthropic.com/v1

model: openai/claude-sonnet-5

max-turns: 100
max-turn-cache-misses: 3000
max-ai-credits: 2000

permissions: read-all

checkout:
  fetch: ["*"]
  fetch-depth: 0

steps:
  - name: Release only from the release stage
    # A release bumps, tags and opens its pull request against the release stage: the chain's
    # last stage, or the default branch with no chain (007 T205). Run anywhere else, it would
    # release work nobody has promoted, so it stops here, before the agent spends anything.
    env:
      RELEASE_STAGE: "main"
      REF_NAME: ${{ github.ref_name }}
    run: |
      set -euo pipefail
      if [ "$REF_NAME" != "$RELEASE_STAGE" ]; then
        echo "::error::A release is cut from ${RELEASE_STAGE}, and this run is at ${REF_NAME}. Start it with the Release button, or run the Work Router at ${RELEASE_STAGE}."
        exit 1
      fi
  - name: Prepare release context
    env:
      GH_TOKEN: ${{ github.token }}
      REPO: ${{ github.repository }}
    run: bash ./.github/actions/release/cut-release/prepare-release-context.sh

safe-outputs:
  report-failure-as-issue: false
  threat-detection: false
  noop:
    max: 1

timeout-minutes: 30

jobs:
  conclude:
    needs: [activation, agent, safe_outputs]
    if: >
      always() &&
      needs.agent.result == 'success' &&
      needs.safe_outputs.result == 'success'
    runs-on: ubuntu-24.04
    permissions:
      contents: write
    steps:
      - name: Download agent output artifact
        id: download-agent-output
        continue-on-error: true
        uses: actions/download-artifact@3e5f45b2cfb9172054b4087a40e8e0b5a5461e7c # v8.0.1
        with:
          pattern: "{${{ needs.activation.outputs.artifact_prefix }}agent,${{ needs.activation.outputs.artifact_prefix }}agent-output-fallback}"
          merge-multiple: true
          path: /tmp/gh-aw/
      - name: Checkout repository
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          token: ${{ github.token }}
          fetch-depth: 0
      - name: Read release notes and determine version
        id: release
        env:
          VERSION_BUMP: ${{ inputs.version-bump }}
        run: bash ./.github/actions/release/cut-release/determine-version.sh
      - name: Write the new version to its source
        if: env.VERSION_SOURCE != 'none'
        env:
          NEW_VERSION: ${{ steps.release.outputs.new_version }}
        run: bash ./.github/actions/release/cut-release/write-version.sh
      - name: Commit, tag, and push
        if: env.VERSION_SOURCE != 'none'
        env:
          NEW_VERSION: ${{ steps.release.outputs.new_version }}
          GH_TOKEN: ${{ github.token }}
        run: bash ./.github/actions/release/cut-release/commit-tag-push.sh
      - name: Create GitHub Release
        if: env.VERSION_SOURCE != 'none'
        env:
          NEW_VERSION: ${{ steps.release.outputs.new_version }}
          GH_TOKEN: ${{ github.token }}
        run: |
          set -euo pipefail
          gh release create "v${NEW_VERSION}" \
            --repo "$GITHUB_REPOSITORY" \
            --title "v${NEW_VERSION}" \
            --notes-file /tmp/release-notes.md
          echo "GitHub Release v${NEW_VERSION} created."
      - name: Publish the notes without a release
        # A repository with no version source has nothing to tag, so the notes
        # are the deliverable (FR-016).
        if: env.VERSION_SOURCE == 'none'
        run: |
          set -euo pipefail
          {
            echo "## Release notes"
            echo
            cat /tmp/release-notes.md
          } >> "$GITHUB_STEP_SUMMARY"
          echo "No version source: notes written to the step summary; nothing bumped or tagged."
      - name: Record the outcome
        if: always()
        uses: ./.github/actions/outcome/record-outcome
        with:
          outcome: ${{ job.status == 'success' && 'acted' || 'failed' }}
          reason: ${{ job.status == 'success' && 'acted' || 'invalid-input' }}
          route: release
          subject: '-'
          detail: "${{ job.status == 'success' && 'The release ran; the run log names the version it cut.' || 'The release conclusion did not finish; the step log says where it stopped.' }}"

  incomplete:
    needs: [agent, safe_outputs]
    if: >
      always() &&
      (needs.agent.result != 'success' || needs.safe_outputs.result != 'success')
    runs-on: ubuntu-24.04
    permissions:
      contents: read
    steps:
      - name: Report release failure
        run: |
          echo "::error::Release agent did not complete successfully."
          echo "The release was not created. Check the agent logs."
          exit 1

---

1. Read `/tmp/gh-aw/agent/git-log.txt`. It contains the commit log since the last
   tag (or the last 50 commits if no tag exists).

2. Read `/tmp/gh-aw/agent/current-version.txt` for the current version.

3. Categorize commits by conventional-commit prefix:
   - `feat:` / `feat(scope):` → Features
   - `fix:` / `fix(scope):` → Bug Fixes
   - `chore:` / `chore(scope):` → Maintenance
   - `docs:` → Documentation
   - `refactor:` → Refactoring
   - `perf:` → Performance
   - Any `BREAKING CHANGE` footer or `!:` prefix → Breaking Changes (top of the notes)

4. Write structured release notes in markdown to `/tmp/gh-aw/agent/release-notes.md`.
   Format:
   - A `## What's Changed` heading
   - Breaking Changes section first (if any)
   - Grouped sections: `### Features`, `### Bug Fixes`, etc.
   - One bullet per commit with the commit message (not the hash)
   - A `**Full Changelog**: <last-tag>...<new-tag>` line at the end
   - Keep it concise and factual. Do not invent changes that are not in the log.

5. Call `noop` and stop. The deterministic `conclude` job reads the notes you wrote
   and handles version bumping, tagging, and release creation.

## Diagram

```mermaid
flowchart TD
    relStart("Work Router<br/>release route<br/>(manual dispatch)") --> relActivation
    relActivation("Activation<br/>Prepare prompt + env") --> relPreAgent
    relPreAgent["Pre-agent<br/>Write git log + version to /tmp"] --> relAgent
    relAgent["Agent<br/>Read commit log<br/>Write release-notes.md"] --> relNoop
    relNoop("Safe Outputs<br/>Process noop") --> relConclude
    relConclude["Conclude<br/>Bump version, commit, tag<br/>push, create GitHub Release"]
    relConclude --> relDone(("Released<br/>Tag + GitHub Release created"))
    relConclude -.->|failure| relFail(("Failed<br/>No tag created"))
    classDef start fill:#ffffff,stroke:#172033,stroke-width:2px,color:#172033
    classDef action fill:#eef0ff,stroke:#554cff,stroke-width:2px,color:#172033
    classDef success fill:#e8f8ec,stroke:#18883c,stroke-width:2px,color:#145a32
    classDef failure fill:#fff0f0,stroke:#ef2929,stroke-width:2px,color:#8b1a2a
    class relStart start
    class relActivation,relPreAgent,relAgent action
    class relDone success
    class relFail failure
```
