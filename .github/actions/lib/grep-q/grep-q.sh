#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/lib/grep-q/grep-q.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# grep_q: `grep -q` that reads all of its input. Sourced, never run.
#
# Under `set -o pipefail`, `producer | grep -q pattern` fails on timing: grep -q exits at its first
# match, the producer, still writing more than a pipe buffer, dies of SIGPIPE, and the pipeline
# reports failure for a pattern that is there (hosted verify 727, 03/12/2026; feature 007 T224).
# grep -c reads to the end, and its exit status is grep -q's: 0 on a match, 1 on none, 2 on an
# error. A script that sources no library writes the same thing inline: `grep -c ... >/dev/null`.
grep_q() { grep -c "$@" >/dev/null; }
