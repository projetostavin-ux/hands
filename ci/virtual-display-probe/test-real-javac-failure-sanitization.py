#!/usr/bin/env python3
"""Synthetic tests for failure-phase reporting and diagnostic secrecy."""
from contextlib import redirect_stdout
from importlib.util import module_from_spec, spec_from_file_location
from io import StringIO
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).with_name("test-real-android-javac.py")
SPEC = spec_from_file_location("real_javac_runner", SCRIPT)
RUNNER = module_from_spec(SPEC)
SPEC.loader.exec_module(RUNNER)


class FailureSanitizationTests(unittest.TestCase):
    def test_exception_types_map_to_fixed_reasons_without_text(self):
        sensitive = "/private/path/compiler.err.cant.resolve SECRET_TOKEN"
        cases = (
            (subprocess.TimeoutExpired(["javac", sensitive], 60, output=sensitive), "subprocess_timeout"),
            (OSError(sensitive), "subprocess_start_failed"),
            (RuntimeError(sensitive), "python_runtime_error"),
            (IndexError(sensitive), "python_index_error"),
            (KeyError(sensitive), "python_key_error"),
            (TypeError(sensitive), "python_type_error"),
        )
        for exception, expected in cases:
            with self.subTest(expected=expected):
                self.assertEqual(RUNNER.failure_from_exception(exception), expected)
                self.assertNotIn(sensitive, RUNNER.failure_line("baseline_compile", expected))

    def test_main_catches_exception_without_traceback_or_message(self):
        secret = "/tmp/PRIVATE_PATH compiler.err.cant.resolve"
        output = StringIO()
        with patch.object(RUNNER, "main_inner", side_effect=RuntimeError(secret)):
            with patch.object(RUNNER, "CURRENT_PHASE", "baseline_compile"):
                with redirect_stdout(output):
                    code = RUNNER.main()
        self.assertEqual(code, 20)
        self.assertEqual(
            output.getvalue().splitlines(),
            [
                "::warning title=Javac differential status::RESULT experiment=failed "
                "phase=baseline_compile reason=python_runtime_error",
                "RESULT experiment=failed phase=baseline_compile reason=python_runtime_error",
            ],
        )
        self.assertNotIn(secret, output.getvalue())
        self.assertNotIn("Traceback", output.getvalue())

    def test_untrusted_phase_and_reason_are_replaced_by_allowlisted_values(self):
        line = RUNNER.failure_line("/tmp/SECRET_TOKEN", "compiler.err.cant.resolve")
        self.assertEqual(
            line,
            "RESULT experiment=failed phase=environment_check reason=python_exception",
        )
        for forbidden in ("SECRET_TOKEN", "/tmp/", "compiler.err."):
            self.assertNotIn(forbidden, line)

    def test_sanitized_header_captures_all_four_fields(self):
        for header, expected in (
            ("RESULT compile=failed diagnostics=3 visible=3 suppressed=0", ("failed", "3", "3", "0")),
            ("RESULT compile=passed diagnostics=24+ visible=24 suppressed=24+", ("passed", "24+", "24", "24+")),
        ):
            match = RUNNER.HEADER.fullmatch(header)
            self.assertIsNotNone(match)
            self.assertEqual(match.groups(), expected)

    def test_java_failure_marker_exposes_only_fixed_phase(self):
        marker = "RESULT status=diagnostic_experiment_failed phase=compiler_invocation"
        self.assertEqual(
            RUNNER.java_failure_reason(marker, "", 3), "java_compiler_invocation"
        )
        self.assertEqual(
            RUNNER.java_failure_reason(
                "RESULT status=diagnostic_experiment_failed phase=compiler_invocation SECRET",
                "",
                3,
            ),
            "collector_execution",
        )

    def test_raw_stdout_stderr_never_becomes_a_reported_label(self):
        raw = "SECRET_TOKEN /tmp/user/compiler.err.cant.resolve"
        self.assertEqual(RUNNER.java_failure_reason(raw, "", 3), "collector_execution")
        self.assertEqual(RUNNER.java_failure_reason("", raw, 3), "collector_stderr")
        for result in (
            RUNNER.java_failure_reason(raw, "", 3),
            RUNNER.java_failure_reason("", raw, 3),
        ):
            report = RUNNER.failure_line("baseline_compile", result)
            for forbidden in ("SECRET_TOKEN", "/tmp/", "compiler.err."):
                self.assertNotIn(forbidden, report)

    def test_successful_javac_output_does_not_change_failure_status(self):
        output = "RESULT compile=failed diagnostics=1 visible=1 suppressed=0\n"
        self.assertIsNone(RUNNER.java_failure_reason(output, "", 0))


if __name__ == "__main__":
    unittest.main(verbosity=2)
