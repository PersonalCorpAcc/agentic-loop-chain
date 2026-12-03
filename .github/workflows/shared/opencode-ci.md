---
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/workflows/shared/opencode-ci.md. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
env:
  RTK_VERSION: "0.44.1"
  RTK_SHA256: "986f29704469b3d1051e2474105c6c75ab8b73651068dcd61612c1fb3938ad95"
description: |
  OpenCode's CI setup: RTK with its OpenCode hook, and the merge of opencode.ci.json into
  opencode.jsonc so the CI agent gets its provider and model config. The setup every engine
  needs is shared/runner-setup.md.

# The merge step at the end is package-owned and required for the agent to resolve its provider
# and models. Do not remove it.
pre-agent-steps:
  - name: Install RTK
    run: |
      set -euo pipefail

      if command -v rtk > /dev/null 2>&1 && rtk --version 2>/dev/null | grep -c "${RTK_VERSION}" >/dev/null; then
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
