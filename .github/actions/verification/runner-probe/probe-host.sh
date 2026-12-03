#!/usr/bin/env bash
# Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/verification/runner-probe/probe-host.sh. Profile digest: 2468b111b54f. Update with `software-factory update --force`; consumer edits may be overwritten.
#
# Can this runner reach a host an agent needs (FR-059, 001 T139)? Asked from the agent tier,
# because that is where the agent runs and where a proxy, a firewall or a private network
# decides: a laptop that reaches the gateway says nothing about a runner that cannot. Any HTTP
# answer, an error status included, is a host that answered; only no answer at all (a name
# that does not resolve, a refused connection, a TLS failure, a timeout) fails.
#
# Environment: HOST_NAME (what the host is, for the message), HOST_URL.

set -uo pipefail

if [ -z "${HOST_URL:-}" ]; then
  echo "::error::No address is projected for the ${HOST_NAME}, so it cannot be reached."
  exit 1
fi

errors="$(mktemp)"
status="$(curl --silent --show-error --output /dev/null --max-time 20 --write-out '%{http_code}' "$HOST_URL" 2>"$errors")"
code=$?
if [ "$code" -ne 0 ]; then
  echo "::error::This runner cannot reach the ${HOST_NAME} at ${HOST_URL} (curl exit ${code}: $(tr -d '\r\n' <"$errors")), so an agent run here fails before it starts."
  exit 1
fi
echo "::notice::This runner reached the ${HOST_NAME} at ${HOST_URL} (HTTP ${status})."
