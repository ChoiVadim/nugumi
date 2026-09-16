#!/usr/bin/env bash
# The stranger eval: unit tests grade the protocol, this grades the promise.
# Every request in Scripts/stranger-eval/cases.json goes to a real agent that
# knows Gizmate only through its MCP server, and the server, never the agent's
# own reply, says whether the request was built.
#
#   Scripts/stranger-eval.sh                every case
#   Scripts/stranger-eval.sh pomodoro       only cases whose id contains "pomodoro"
#   HARNESS=codex Scripts/stranger-eval.sh  through codex exec instead of claude -p
#
# Needs a running Gizmate and the gizmo shim (swift build). Environment:
#   HARNESS          claude (default) or codex, with the account this shell has
#   MODEL            passed to the harness as its model; its own default when unset
#   TIMEOUT_SECONDS  wall clock per case, default 900
#   GIZMO            the shim to connect through, default .build/debug/gizmo
#
# Writes .build/stranger-eval/report.json, and each case's transcript and reply
# under .build/stranger-eval/<case id>/. Deletes every eval.* gizmo before and
# after the run. Exits 0 when every case is built, 1 when one is not, 2 when the
# eval could not run.
set -euo pipefail
exec /usr/bin/env python3 "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/stranger-eval/eval.py" "$@"
