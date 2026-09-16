# Lessons

Rules written after a correction, so the same mistake is not made twice.

## 2026-09-16

- **The cmux panes are the user's layout, not scratch space.** The first cmux
  skill opened a pane per test and closed it after. The user keeps named panes
  (`main`, `dev1`, `dev2`, `tester1`, `tester2`) and wants them reused. Rule:
  take the first free pane of the role (idle `%` prompt), open a new one only
  when none is free, never close a pane you did not open.
- **`main` orchestrates, it does not work.** Dispatch, watch, route, keep docs
  and history clean. If every pane is busy, wait; do not pick the task up.
- **A dev's commit can sweep in main's edits.** dev1 committed CLAUDE.md and
  the tester brief inside a feature commit because both were modified in the
  same worktree. Rule: main commits its docs the moment they are written, with
  `git commit -- <paths>` so the shared index is left alone, and tells devs to
  stage by path. If it still happens, split the commit with a temp index and a
  compare-and-swap `git update-ref`; never `reset` under a working dev.
