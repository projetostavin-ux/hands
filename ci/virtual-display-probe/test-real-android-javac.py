#!/usr/bin/env python3
"""Compile only the two transformed API-31 sources and validate redacted output."""
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
HARNESS = HERE / "RealAndroidJavacDiagnosticProbe.java"
PREPARE = HERE / "prepare-real-javac-sources.py"
ROW = re.compile(
    r"RESULT source=(ProbeInstrumentation\.java|ProbeActivity\.java) "
    r"line=([1-9][0-9]*) column=([1-9][0-9]*) "
    r"category=(SYMBOL_NOT_FOUND|MISSING_TYPE|TYPE_MISMATCH|SYNTAX|ERROR|WARNING|NOTE|OTHER)"
)
COUNT = r"(?:0|[1-9]|1[0-9]|2[0-4]|24\+)"
VISIBLE = r"(?:0|[1-9]|1[0-9]|2[0-4])"
HEADER = re.compile(
    rf"RESULT compile=(passed|failed) diagnostics={COUNT} "
    rf"visible={VISIBLE} suppressed={COUNT}"
)


def run_quiet(args, timeout=60):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout, check=False)


def main() -> int:
    sdk = Path(__import__("os").environ.get("ANDROID_HOME", ""))
    android_jar = sdk / "platforms" / "android-31" / "android.jar"
    if not android_jar.is_file():
        print("RESULT experiment=failed reason=android31_unavailable")
        return 2
    with tempfile.TemporaryDirectory(prefix="vd-real-javac-") as temp_name:
        temp = Path(temp_name)
        sources = temp / "sources"
        prep = run_quiet([sys.executable, str(PREPARE), str(sources)])
        if prep.returncode != 0 or prep.stdout.splitlines() != ["RESULT source_prepare=passed"] or prep.stderr:
            print("RESULT experiment=failed reason=source_prepare")
            return 3

        helper_classes = temp / "helper-classes"
        helper_classes.mkdir()
        helper_compile = run_quiet(["javac", "-proc:none", "-encoding", "UTF-8", "-d",
                                    str(helper_classes), str(HARNESS)])
        if helper_compile.returncode != 0 or helper_compile.stdout or helper_compile.stderr:
            print("RESULT experiment=failed reason=collector_harness_compile")
            return 4

        classes = temp / "probe-classes"
        result = run_quiet(["java", "-cp", str(helper_classes), "RealAndroidJavacDiagnosticProbe",
                            str(sources / "ProbeInstrumentation.java"),
                            str(sources / "ProbeActivity.java"), str(android_jar), str(classes)])
        if result.returncode != 0 or result.stderr:
            print("RESULT experiment=failed reason=collector_execution")
            return 5
        lines = result.stdout.splitlines()
        if not lines or HEADER.fullmatch(lines[0]) is None or len(lines) - 1 > 24:
            print("RESULT experiment=failed reason=invalid_sanitized_summary")
            return 6
        if lines[0].startswith("RESULT status="):
            print("RESULT experiment=failed reason=collector_self_test")
            return 7

        safe_sources = {
            "ProbeInstrumentation.java": sources / "ProbeInstrumentation.java",
            "ProbeActivity.java": sources / "ProbeActivity.java",
        }
        for row in lines[1:]:
            match = ROW.fullmatch(row)
            if match is None:
                print("RESULT experiment=failed reason=invalid_sanitized_row")
                return 8
            label, line_text, column_text, _category = match.groups()
            source_lines = safe_sources[label].read_text(encoding="utf-8").splitlines()
            line_number, column_number = int(line_text), int(column_text)
            if line_number > len(source_lines) or column_number > len(source_lines[line_number - 1]):
                print("RESULT experiment=failed reason=out_of_range_position")
                return 9
        for forbidden in (str(HERE.parent.parent), "compiler.err.", "cannot find symbol",
                          "ActivityManager", "FLAG_PRIVATE", "PRIVATE_SENTINEL", "::error"):
            if forbidden in result.stdout:
                print("RESULT experiment=failed reason=output_not_sanitized")
                return 10

        # Only emit workflow commands after every output line passes the strict
        # allowlist and every source position has been checked against that file.
        header = HEADER.fullmatch(lines[0])
        if header.group(1) == "failed":
            print(f"::warning title=Sanitized javac result::{lines[0]}")
        else:
            print(f"::notice title=Sanitized javac result::{lines[0]}")
        for row in lines[1:]:
            # ROW.fullmatch above guarantees this contains only fixed labels,
            # decimal positions, and an allowlisted category (no command syntax).
            print(f"::notice title=Sanitized javac diagnostic::{row}")

        safe_summary = ["# Real Android javac compile-only diagnostic", "", "RESULT experiment=passed", *lines, ""]
        summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
        if summary_path:
            with open(summary_path, "a", encoding="ascii") as summary:
                summary.write("\n".join(safe_summary))
        print("RESULT experiment=passed")
        for line in lines:
            print(line)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
