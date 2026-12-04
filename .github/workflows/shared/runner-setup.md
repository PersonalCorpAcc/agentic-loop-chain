---
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/workflows/shared/runner-setup.md. Profile digest: 304e4188ca5b. Update with `software-factory update --force`; consumer edits may be overwritten.
description: |
  The runner setup every worker needs, whatever its engine: the sandbox's Compose plugin, the
  runner preflight, ripgrep, and the optional memory and code-graph tools. Engine-specific
  setup is the engine's own include (shared/opencode-ci.md for OpenCode).

# Nothing here may name a stack or an engine. It was part of shared/opencode-ci.md until
# 02/12/2026, which only OpenCode's workers import, so a Claude Code worker ran without the
# preflight, the stale-container sweep, ripgrep or the memory tool (deep review D13).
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
        echo "ripgrep already installed: $(rg --version | awk 'NR <= 1')"
        exit 0
      fi

      # ARC runner pods have no root, so ripgrep comes from its release tarball into a
      # user-writable prefix instead of apt.
      mkdir -p "$HOME/.local/bin"
      curl -sSfL https://github.com/BurntSushi/ripgrep/releases/download/14.1.1/ripgrep-14.1.1-x86_64-unknown-linux-musl.tar.gz         | tar -xz --strip-components=1 -C "$HOME/.local/bin" --wildcards "*/rg"
      echo "$HOME/.local/bin" >> "$GITHUB_PATH"
      rg --version

  # NOTE: playwright-cli and SQL Server startup steps are not part of the shared CI
  # baseline. The agent path captures no visual evidence: it cannot reach a browser
  # from inside the awf sandbox, and a screenshot with no baseline to compare against
  # gated nothing. Screenshots are the `evidence` template's job, outside the agent, from the
  # change's verification plan (feature 009 FR-027). If
  # you need playwright-cli or SQL Server inside the agent sandbox for other reasons,
  # add them as consumer-specific steps after the shared baseline.

---
