#!/usr/bin/env bash
# The replica eval: can a stranger's agent rebuild the gizmos the person
# already has, at the same quality? Every request in
# Scripts/stranger-eval/replica-cases.json names an original; a harness that
# never sees it (sandbox-exec hides this project and Gizmate's support
# directory, replica_proxy.py hides every other gizmo over MCP) rebuilds it
# from the request alone, and a judge that does see it compares the two.
#
#   Scripts/replica-eval.sh               every case
#   Scripts/replica-eval.sh clipboard     cases whose id or request contains "clipboard"
#   HARNESS=codex Scripts/replica-eval.sh through codex exec instead of claude -p
#
# Same environment as Scripts/stranger-eval.sh, plus JUDGE_MODEL for the judge.
# Writes .build/replica-eval/report.json and, per case, its transcript, the
# replica's manifest (replica.json), the judge's verdict (judge.json) and what
# the proxy refused (proxy.jsonl). Leaves the person's library as it found it.
set -euo pipefail
exec /usr/bin/env python3 "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/stranger-eval/replica.py" "$@"
