#!/usr/bin/env python3
"""Tests for the stranger eval's own logic, the parts that need no running
Gizmate and no harness.

    python3 -m unittest discover -s Scripts/stranger-eval
"""

import importlib.util
import json
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("stranger_eval", os.path.join(HERE, "eval.py"))
stranger_eval = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stranger_eval)

with open(os.path.join(HERE, "cases.json")) as handle:
    CASES = {case["id"]: case for case in json.load(handle)["cases"]}


def locked():
    return True


def unlocked():
    return False


def never_read():
    raise AssertionError("the lock is read only for a case that acts on the screen")


class LockedScreenSkipTests(unittest.TestCase):
    def test_a_case_that_acts_on_the_screen_is_skipped_while_locked(self):
        for case_id, capability in (("eval.window-left-half", "window.place"),
                                    ("eval.dark-mode-toggle", "system.appearance")):
            reason = stranger_eval.skip_reason(CASES[case_id], {}, locked=locked)
            self.assertEqual(reason, "screen locked: %s refuses while it is, so no preview can pass" % capability)

    def test_it_runs_while_unlocked(self):
        for case_id in ("eval.window-left-half", "eval.dark-mode-toggle"):
            self.assertIsNone(stranger_eval.skip_reason(CASES[case_id], {}, locked=unlocked))

    def test_the_fixture_discriminates(self):
        # Every case that skips on a lock names only screen capabilities, and
        # some case names none of them, so a skip on every case would fail here.
        skipped = {case_id for case_id, case in CASES.items()
                   if stranger_eval.skip_reason(case, {}, locked=locked) and not case.get("skip")}
        self.assertEqual(skipped, {"eval.window-left-half", "eval.dark-mode-toggle", "eval.jump-to-app"})

    def test_a_case_with_no_screen_capability_never_reads_the_lock(self):
        for case_id in ("eval.open-clipboard-url", "eval.korean-to-clipboard", "eval.next-events"):
            self.assertIsNone(stranger_eval.skip_reason(CASES[case_id], {}, locked=never_read))

    def test_a_case_that_also_needs_another_capability_is_not_skipped(self):
        case = {"id": "eval.fixture", "request": "", "built": {"capability": ["window.place", "system.open"]}}
        self.assertIsNone(stranger_eval.skip_reason(case, {}, locked=locked))

    def test_an_unavailable_capability_still_names_this_copy(self):
        reason = stranger_eval.skip_reason(CASES["eval.window-left-half"],
                                           {"window.place": "Accessibility is off."}, locked=locked)
        self.assertEqual(reason, "capability unavailable on this copy: window.place: Accessibility is off.")

    def test_the_lock_reads_as_a_boolean_on_this_mac(self):
        self.assertIsInstance(stranger_eval.screen_locked(), bool)


if __name__ == "__main__":
    unittest.main()
