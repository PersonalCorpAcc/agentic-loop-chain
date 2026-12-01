---
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/workflows/shared/opencode-ci.md. Profile digest: 2f3aa67d1219. Update with `software-factory update --force`; consumer edits may be overwritten.
env:
  RTK_VERSION: "0.44.1"
  RTK_SHA256: "986f29704469b3d1051e2474105c6c75ab8b73651068dcd61612c1fb3938ad95"
description: |
  Shared CI setup for the toolkit's agent workflows. Installs pinned tooling and merges
  opencode.ci.json into opencode.jsonc so the CI agent gets its provider and model config.

  Stack-agnostic: every toolchain step (the .NET SDK, pnpm and Node, Go) comes from the
  stack packs' own imports, `shared/stack-<pack>.md`, and the specification tool is
  installed by the workers that call it (FR-017, FR-088). The merge step below is
  package-owned and required for the agent to resolve its provider and its models.

# Nothing here may name a stack: a Go, npm or .NET-only repository imports this file too, and a
# .NET setup or a pnpm install in it fails there (review WF-05). Toolchain steps belong in a
# pack's `setupSteps`. The merge step at the end is package-owned and required for the agent to
# resolve its provider and models. Do not remove it.
pre-agent-steps:
  - name: Create agent scratch directory
    run: mkdir -p .opencode/.tmp

  - name: Install the Docker Compose plugin
    # The ARC runner image ships the docker CLI without the compose plugin, and awf drives its
    # sandbox with `docker compose up`. User-space install; no root required.
    run: |
      set -euo pipefail
      if docker compose version >/dev/null 2>&1; then
        echo "compose already present"; exit 0
      fi
      mkdir -p "$HOME/.docker/cli-plugins"
      curl -sSfL "https://github.com/docker/compose/releases/download/v2.39.2/docker-compose-linux-x86_64"         -o "$HOME/.docker/cli-plugins/docker-compose"
      chmod +x "$HOME/.docker/cli-plugins/docker-compose"
      docker compose version

  - name: Runner preflight
    # Every baseline step is user-space, so a runner that lacks one of these fails
    # later with a message about something else: a sandbox that will not start, an
    # install into a read-only prefix, a classifier that reads every label as absent.
    # Say which one is missing, once, here (FR-070). The sandbox also names its
    # containers, and a persistent runner keeps them between jobs.
    run: |
      set -euo pipefail
      missing=""
      docker info >/dev/null 2>&1 || missing="the container daemon"
      [ -n "$missing" ] || docker compose version >/dev/null 2>&1 || missing="the Docker Compose plugin"
      [ -n "$missing" ] || command -v jq >/dev/null 2>&1 || missing="jq"
      [ -n "$missing" ] || { mkdir -p "$HOME/.local" && [ -w "$HOME/.local" ]; } || missing="a writable \$HOME/.local"
      if [ -n "$missing" ]; then
        echo "::error::Runner preflight failed: this runner has no $missing, and every baseline step is user-space and needs it."
        exit 1
      fi
      stale="$(docker ps -aq --filter 'name=^awf-' --filter 'name=^awmg-' 2>/dev/null || true)"
      if [ -n "$stale" ]; then
        # shellcheck disable=SC2086
        docker rm -f $stale >/dev/null
        echo "Removed $(printf '%s\n' "$stale" | wc -l | tr -d ' ') sandbox container(s) a previous job left behind."
      fi
      echo "Runner preflight passed."

  - name: Install ripgrep
    run: |
      set -euo pipefail

      if command -v rg > /dev/null 2>&1; then
        echo "ripgrep already installed: $(rg --version | head -1)"
        exit 0
      fi

      # ARC runner pods have no root, so ripgrep comes from its release tarball into a
      # user-writable prefix instead of apt.
      mkdir -p "$HOME/.local/bin"
      curl -sSfL https://github.com/BurntSushi/ripgrep/releases/download/14.1.1/ripgrep-14.1.1-x86_64-unknown-linux-musl.tar.gz         | tar -xz --strip-components=1 -C "$HOME/.local/bin" --wildcards "*/rg"
      echo "$HOME/.local/bin" >> "$GITHUB_PATH"
      rg --version

  - name: Install RTK
    run: |
      set -euo pipefail

      if command -v rtk > /dev/null 2>&1 && rtk --version 2>/dev/null | grep -q "${RTK_VERSION}"; then
        echo "RTK ${RTK_VERSION} already installed"
        exit 0
      fi

      tarball="$RUNNER_TEMP/rtk.tar.gz"
      curl -fsSL -o "$tarball" \
        "https://github.com/rtk-ai/rtk/releases/download/v${RTK_VERSION}/rtk-x86_64-unknown-linux-musl.tar.gz"
      echo "${RTK_SHA256}  $tarball" | sha256sum --check --strict

      tar -xzf "$tarball" -C "$RUNNER_TEMP"
      mkdir -p "$HOME/.local/bin"
      install -m 0755 "$RUNNER_TEMP/rtk" "$HOME/.local/bin/rtk"
      echo "$HOME/.local/bin" >> "$GITHUB_PATH"

      rtk --version
      rtk init -g --opencode --auto-patch

  # NOTE: playwright-cli and SQL Server startup steps are not part of the shared CI
  # baseline. The agent path captures no visual evidence: it cannot reach a browser
  # from inside the awf sandbox, and a screenshot with no baseline to compare against
  # gated nothing. Screenshots are the `evidence` template's job, outside the agent, from the
  # change's verification plan (feature 009 FR-027). If
  # you need playwright-cli or SQL Server inside the agent sandbox for other reasons,
  # add them as consumer-specific steps after the shared baseline.

  - name: Merge the CI-only OpenCode provider into opencode.jsonc
    run: |
      set -euo pipefail

      CONFIG=opencode.jsonc
      FRAGMENT=opencode.ci.json

      [ -f "$FRAGMENT" ] || { echo "::error::$FRAGMENT is missing from the checkout"; exit 1; }

      # Pure JSON on purpose, not JSONC: jq cannot parse `//` comments, and a naive
      # comment-stripper would corrupt the `http://` inside the provider's api URL.
      jq -e . "$FRAGMENT" > /dev/null \
        || { echo "::error::$FRAGMENT is not valid JSON. Comments are not allowed in it."; exit 1; }

      # Despite the .jsonc name, this file is committed in this repository and is read by
      # jq below, so it must contain no comments. A single `//` line fails the merge with
      # "Invalid numeric literal", which names neither the file nor the reason.
      if [ -f "$CONFIG" ] && ! jq -e . "$CONFIG" > /dev/null 2>&1; then
        echo "::error::$CONFIG is tracked and must be comment-free JSON: jq cannot parse it."
        exit 1
      fi

      # opencode.jsonc is untracked in most repositories, so it usually does not exist here.
      # Create it from the fragment when absent, merge when a checkout did provide one.
      if [ -f "$CONFIG" ]; then
        merged=$(jq -s '.[0] * .[1]' "$CONFIG" "$FRAGMENT")
      else
        merged=$(jq -S . "$FRAGMENT")
      fi

      printf '%s\n' "$merged" > "$CONFIG"

      # gh-aw's own "Write OpenCode Config" step runs next and merges its base config with
      # `$existing * $base`. Base wins on conflicting keys, but it defines neither `model`
      # nor this provider, so both survive and `awf-proxy` is added alongside.
      echo "Wrote $CONFIG from $FRAGMENT:"
      jq -r '"  model: \(.model // "unset")", "  plugins: \(.plugin // [] | join(", "))", "  providers: \(.provider // {} | keys | join(", "))"' "$CONFIG"
---
