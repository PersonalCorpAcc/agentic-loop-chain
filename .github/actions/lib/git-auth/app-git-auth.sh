#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/git-auth/app-git-auth.sh. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Point `origin` at this repository and carry GH_TOKEN to git per command (FR-067). Sourced by
# every release script that pushes, so there is one way the release authenticates.
#
# The checkout persists no credentials, so GH_TOKEN reaches `gh` and not git, and a push fails
# with "could not read Username". Carried through git's own environment rather than written into
# the remote URL, which .git/config would keep and every later step would inherit.
#
# Environment: GH_TOKEN, GITHUB_SERVER_URL, GITHUB_REPOSITORY. REMOTE_URL overrides the remote,
# which is otherwise this repository on this forge; a test points it at a local bare repository.

# shellcheck shell=bash

app_git_auth() {
  local host="${GITHUB_SERVER_URL#https://}"
  git remote set-url origin "${REMOTE_URL:-https://${host}/${GITHUB_REPOSITORY}.git}"
  GIT_CONFIG_COUNT=1
  GIT_CONFIG_KEY_0=http.extraheader
  GIT_CONFIG_VALUE_0="Authorization: Basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
  export GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
}
