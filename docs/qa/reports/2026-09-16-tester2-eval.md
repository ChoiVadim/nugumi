# Tester 2 stranger-eval report — 2026-09-16

## Scope and setup

- Tester: `tester2`
- Harness: Codex (`HARNESS=codex`)
- Running app observed before the run: `.build/arm64-apple-macosx/debug/Gizmate` (the app was not launched or restarted by this test)
- Attached MCP command: `/Users/vadimchoi/Documents/vadim/translater/dist/Gizmate.app/Contents/MacOS/gizmo mcp`
- Contract reviewed: `CLAUDE.md`, “Tool generation: the validation set”
- Evaluator header reviewed: `Scripts/stranger-eval.sh`
- Case IDs checked from `Scripts/stranger-eval/cases.json` before filtering
- No computer-use input or screenshots were used.

The runs were sequential because every invocation rewrites `.build/stranger-eval/report.json` and mutates the same Gizmate library/workspace during cleanup.

## Commands and stdout

### 1. Count smoke test

Command:

```sh
HARNESS=codex Scripts/stranger-eval.sh count
```

The filter matched only `eval.word-char-count`. Summary output:

```text
built                    eval.word-char-count       11 calls (0 failed)     68s
cleanup: deleted 1 eval gizmo(s) and their placements
1 of 1 built; report: .build/stranger-eval/report.json
```

Exit status: `0`.

Immediate JSON verification agreed with stdout: `filter` was `count`; the only case had verdict `built`, 11 total calls, 0 failed calls, `seconds: 68`, ring placement, and an empty `differences` array.

### 2. Korean filter

Command:

```sh
HARNESS=codex Scripts/stranger-eval.sh korean
```

This intentionally matched two case IDs. Summary output:

```text
built                    eval.korean-to-clipboard   9 calls (0 failed)      67s
built                    eval.polite-korean         10 calls (0 failed)     56s
cleanup: deleted 2 eval gizmo(s) and their placements
2 of 2 built; report: .build/stranger-eval/report.json
```

Exit status: `0`.

Immediate JSON verification agreed for both cases. Both were enabled prompt tools on the ring, acquired `selection`, delivered to `clipboard`, and had empty `differences` arrays. The report recorded 9/0 calls and 67 seconds for `eval.korean-to-clipboard`, and 10/0 calls and 56 seconds for `eval.polite-korean`.

### 3. Folder filter

Command:

```sh
HARNESS=codex Scripts/stranger-eval.sh folder
```

Output:

```text
stranger-eval: no case id contains 'folder'.
```

Exit status: `2`. No evaluator summary line or new report was produced; `.build/stranger-eval/report.json` still contained the preceding Korean run. The likely intended case is `eval.reveal-in-finder`, whose request contains “folder” but whose ID does not. This behavior follows the documented case-ID substring rule, but makes the requested literal `folder` filter unusable.

### 4. CSV filter

Command:

```sh
HARNESS=codex Scripts/stranger-eval.sh csv
```

Summary output:

```text
built                    eval.table-to-csv          15 calls (0 failed)    111s
cleanup: deleted 1 eval gizmo(s) and their placements, put back r7.pomodoro to the left edge
  not put back: r8.dates was deleted during the eval; gizmos_restore brings it back
  not put back: r8.flight was deleted during the eval; gizmos_restore brings it back
  not put back: r8.load was deleted during the eval; gizmos_restore brings it back
  not put back: r8.polite-no was deleted during the eval; gizmos_restore brings it back
  not put back: r8.read-clipboard was deleted during the eval; gizmos_restore brings it back
  not put back: r8.scratchpad was deleted during the eval; gizmos_restore brings it back
  not put back: r8.shorten was deleted during the eval; gizmos_restore brings it back
  not put back: r8.url-title was deleted during the eval; gizmos_restore brings it back
  not put back: r8.zip-images was deleted during the eval; gizmos_restore brings it back
1 of 1 built; report: .build/stranger-eval/report.json
```

Exit status: `0`.

Immediate JSON verification agreed on `built`, 15 total calls, 0 failed calls, 111 seconds, ring placement, and no shape differences. Its operation was a prompt with `screenshotText` acquisition and `clipboard` delivery. The JSON `cleanup` object also recorded the one restored placement and all nine `notPutBack` entries shown above.

The case's recorded call list contains no delete call, so this test does not attribute the nine deletions to the stranger agent. They may have been concurrent mutations. Regardless of cause, the evaluator finished without leaving the library exactly as its baseline found it.

### 5. Pomodoro filter

Command:

```sh
HARNESS=codex Scripts/stranger-eval.sh pomodoro
```

Summary output:

```text
could not build          eval.pomodoro              4 calls (0 failed)      28s  COULD NOT BUILD: eval.pomodoro already exists and cannot be created as a new gizmo under that exact id
cleanup: deleted 0 eval gizmo(s) and their placements
0 of 1 built; report: .build/stranger-eval/report.json
```

Exit status: `1`.

Immediate JSON verification agreed: verdict `could not build`, 4 total calls, 0 failed calls, 28 seconds, no timeout/disconnect/harness error, and the same reason. `gizmos_inspect` exposed an already-deleted `eval.pomodoro` revision. The stranger correctly declined to restore or reuse it under the evaluator instructions.

### 6. Calendar filter

Command:

```sh
HARNESS=codex Scripts/stranger-eval.sh calendar
```

Output:

```text
stranger-eval: no case id contains 'calendar'.
```

Exit status: `2`. No evaluator summary line or new report was produced; `.build/stranger-eval/report.json` still contained the Pomodoro run. The likely intended case is `eval.next-events`, whose request is about calendar events but whose ID does not contain `calendar`. As with `folder`, this follows the documented ID-filter rule but makes the requested literal filter unusable.

## JSON report shape and fidelity

For completed runs, `.build/stranger-eval/report.json` had these top-level keys:

```text
cases, cleanup, commit, filter, finishedAt, harness, leftFromEarlier,
model, startedAt, timeoutSeconds
```

Each case had these keys:

```text
built, calls, claim, differences, disconnected, exitCode, from,
harnessError, id, observed, otherTools, reason, reply, request, seconds,
timedOut, transcript, verdict
```

`calls` contained `total`, `failed`, `byTool`, and an ordered `list` with each MCP tool name, failure flag, and gizmo ID when applicable. Each completed case named a transcript under `.build/stranger-eval/<case-id>/transcript.jsonl`. The successful reports included the observed experience, runtime/acquisition/delivery shape, enabled state, revision, and placement. The Pomodoro non-build legitimately had no observed built shape; its reason and claim were present.

There is no top-level `summary` object. The stdout aggregate is derivable from `cases`, while cleanup information is stored separately in `cleanup` and `leftFromEarlier`. For every invocation that produced a report, the per-case JSON values inspected immediately after that invocation matched the stdout verdict, call totals, failure totals, elapsed seconds, and cleanup lines.

The two no-match invocations exit before writing a report. Consumers must not treat the existing report file as belonging to those failed filter requests.

## Cleanup verification

After all requested invocations, I called `gizmos_list` through the configured MCP shim and selected IDs beginning with `eval.`.

- Active `eval.*` gizmos: `0`
- Deleted `eval.*` entries still returned by `gizmos_list`: `19`
- Every returned `eval.*` entry was disabled and unreachable, but retained one or more `availableRevisions`.

Therefore cleanup succeeded only in the active/workspace sense. It did **not** satisfy the strict check “`gizmos_list` shows no `eval.*` gizmo.” The retained tombstones include `eval.pomodoro`, `eval.word-char-count`, both Korean cases, and `eval.table-to-csv`.

## Differences from the CLAUDE.md contract

1. **Deleted eval identities make the validation set non-repeatable.** The contract says cleanup deletes every `eval.*` gizmo before and after a run. Although no active eval gizmo remained, deleted records and revisions remained listable. `eval.pomodoro` then could not be created under its required deterministic ID, producing `could not build` before staging. Cleanup needs to remove or otherwise make deleted eval IDs reusable if the suite is meant to be rerunnable.

2. **The library was not left exactly as found after the CSV run.** Cleanup restored `r7.pomodoro` to the left edge but reported nine pre-existing `r8.*` gizmos as deleted during the run and not put back. The report does not prove who deleted them, so concurrent mutation remains possible, but the documented postcondition was not achieved.

3. **The requested human-language filters do not select the intended cases.** `folder` and `calendar` both exit 2 because filtering is only against case IDs. This agrees with CLAUDE.md's stated filter semantics, so it is not an implementation/contract contradiction; it is a mismatch between the requested eval commands and the current case IDs (`eval.reveal-in-finder` and `eval.next-events`).

The evaluator itself stayed connected, produced no harness errors or timeouts, and accurately reported the four invocations that reached case execution.
