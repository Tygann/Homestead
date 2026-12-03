#!/usr/bin/env python3
"""Regression tests for Xcode result validation, without macOS."""

import contextlib
import io
import json
import subprocess
from unittest.mock import patch
import unittest


import verify_xcresult_tests as guard


def node(kind, name, *children, **extra):
    return dict(nodeType=kind, name=name, children=list(children), **extra)


def report(*bundles):
    return {"testNodes": [node("Test Plan", "Homestead", *bundles)]}


class ResultTests(unittest.TestCase):
    def test_swift_testing_execution_with_empty_xctest_sibling(self):
        empty = node("Test Suite", "Selected tests", result="Passed")
        suite = node("Test Suite", "Sync", node("Test Case", "runs(_:)", result="Passed",
                     nodeIdentifierURL="test://com.apple.xcode/Homestead/HomesteadTests/Sync/runs(_:)"))
        paths = guard.executed_paths(report(node("Unit test bundle", "HomesteadTests", empty, suite)))
        self.assertEqual(paths, {("HomesteadTests", "Sync", "runs")})
        self.assertEqual(guard.missing_selectors(paths, ["HomesteadTests", "HomesteadTests/Sync"]), [])
        self.assertEqual(guard.missing_selectors(paths, ["HomesteadTests/Missing"]), ["HomesteadTests/Missing"])

    def test_every_specific_ui_selector_must_execute(self):
        suite = node("Test Suite", "SettingsTests",
                     node("Test Case", "testDark()", result="Passed", nodeIdentifier="SettingsTests/testDark()"),
                     node("Test Case", "testLight()", result="Skipped"))
        paths = guard.executed_paths(report(node("UI test bundle", "HomesteadUITests.xctest", suite)))
        self.assertEqual(guard.missing_selectors(paths, [
            "HomesteadUITests/SettingsTests/testDark", "HomesteadUITests/SettingsTests/testLight",
        ]), ["HomesteadUITests/SettingsTests/testLight"])

    def test_empty_report_does_not_satisfy_full_target(self):
        self.assertEqual(guard.missing_selectors(guard.executed_paths(report()), ["HomesteadTests"]),
                         ["HomesteadTests"])

    def test_cli_rejects_unreadable_result_bundle(self):
        with patch("sys.argv", ["guard", "absent.xcresult", "HomesteadTests"]), \
                patch.object(guard.subprocess, "check_output",
                             side_effect=subprocess.CalledProcessError(1, "xcresulttool")), \
                contextlib.redirect_stderr(io.StringIO()) as stderr, self.assertRaises(SystemExit) as error:
            guard.main()
        self.assertEqual(error.exception.code, 1)
        self.assertIn("Could not read test results in absent.xcresult", stderr.getvalue())

    def test_cli_rejects_partial_results_for_actual_settings_selectors(self):
        payload = report(node("UI test bundle", "HomesteadUITests", node("Test Suite", "HomesteadUITests",
            node("Test Case", "testAppearanceThemePicker()", result="Passed"),
            node("Test Case", "testSettingsNotificationsRow()", result="Skipped"))))
        selectors = ["HomesteadUITests/HomesteadUITests/testAppearanceThemePicker",
                     "HomesteadUITests/HomesteadUITests/testSettingsNotificationsRow"]
        with patch("sys.argv", ["guard", "sample.xcresult", *selectors]), \
                patch.object(guard.subprocess, "check_output", return_value=json.dumps(payload)), \
                contextlib.redirect_stderr(io.StringIO()) as stderr, self.assertRaises(SystemExit) as error:
            guard.main()
        self.assertEqual(error.exception.code, 1)
        self.assertIn("No executed test cases for: " + selectors[1], stderr.getvalue())

    def test_empty_or_skipped_does_not_satisfy_full_target(self):
        suite = node("Test Suite", "Sync", node("Test Case", "skip()", result="Skipped"), result="Passed")
        paths = guard.executed_paths(report(node("Unit test bundle", "HomesteadTests", suite)))
        self.assertEqual(paths, set())
        self.assertEqual(guard.missing_selectors(paths, ["HomesteadTests"]), ["HomesteadTests"])

    def test_wrong_target_cannot_satisfy_matching_suite(self):
        paths = guard.executed_paths(report(node("Unit test bundle", "OtherTests",
            node("Test Suite", "Sync", node("Test Case", "test()", result="Expected Failure")))))
        self.assertEqual(guard.missing_selectors(paths, ["HomesteadTests/Sync", "OtherTests/Sync"]),
                         ["HomesteadTests/Sync"])

    def test_matching_prefix_must_end_at_component_boundary(self):
        paths = {("HomesteadTests", "SyncTestsLonger", "testOther")}
        self.assertEqual(guard.missing_selectors(paths, ["HomesteadTests/SyncTests"]),
                         ["HomesteadTests/SyncTests"])

    def test_xctest_qualified_suite_is_normalized(self):
        suite = node("Test Suite", "HomesteadUITests.SettingsTests",
                     node("Test Case", "testDark()", result="Passed"))
        paths = guard.executed_paths(report(node("UI test bundle", "HomesteadUITests", suite)))
        self.assertEqual(guard.missing_selectors(paths, ["HomesteadUITests/SettingsTests/testDark"]), [])


if __name__ == "__main__":
    unittest.main()
