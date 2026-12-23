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
CASE = re.compile(r"RESULT case=(baseline|explicit_runnable)")
CANDIDATE = re.compile(r"RESULT candidate=(c1|c2|c3) matched=(yes|no)")
COUNT = r"(?:0|[1-9]|1[0-9]|2[0-4]|24\+)"
VISIBLE = r"(?:0|[1-9]|1[0-9]|2[0-4])"
HEADER = re.compile(
    rf"RESULT compile=(passed|failed) diagnostics={COUNT} "
    rf"visible={VISIBLE} suppressed={COUNT}"
)


def run_quiet(args, timeout=60):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout, check=False)


def count_value(value: str) -> int:
    return 25 if value == "24+" else int(value)


def main() -> int:
    sdk = Path(os.environ.get("ANDROID_HOME", ""))
    android_jar = sdk / "platforms" / "android-31" / "android.jar"
    if not android_jar.is_file():
        print("RESULT experiment=failed reason=android31_unavailable")
        return 2
    with tempfile.TemporaryDirectory(prefix="vd-real-javac-") as temp_name:
        temp = Path(temp_name)
        baseline = temp / "baseline" / "sources"
        prep = run_quiet([sys.executable, str(PREPARE), str(baseline)])
        if prep.returncode != 0 or prep.stdout.splitlines() != ["RESULT source_prepare=passed"] or prep.stderr:
            print("RESULT experiment=failed reason=source_prepare")
            return 3

        variant = temp / "explicit-runnable" / "sources"
        variant.mkdir(parents=True)
        for name in ("ProbeInstrumentation.java", "ProbeActivity.java"):
            text = (baseline / name).read_text(encoding="utf-8")
            if name == "ProbeInstrumentation.java":
                original = "runOnMainSync(p::dismiss);"
                replacement = "runOnMainSync(new Runnable(){public void run(){p.dismiss();}});"
                if text.count(original) != 1:
                    print("RESULT experiment=failed reason=variant_transform_mismatch")
                    return 4
                text = text.replace(original, replacement)
            (variant / name).write_text(text, encoding="utf-8")

        helper_classes = temp / "helper-classes"
        helper_classes.mkdir()
        helper_compile = run_quiet(["javac", "-proc:none", "-encoding", "UTF-8", "-d",
                                    str(helper_classes), str(HARNESS)])
        if helper_compile.returncode != 0 or helper_compile.stdout or helper_compile.stderr:
            print("RESULT experiment=failed reason=collector_harness_compile")
            return 5

        safe_cases = []
        for case, sources, mode in (("baseline", baseline, "baseline"),
                                    ("explicit_runnable", variant, "variant")):
            classes = temp / (case + "-classes")
            args = ["java", "-cp", str(helper_classes), "RealAndroidJavacDiagnosticProbe",
                    str(sources / "ProbeInstrumentation.java"),
                    str(sources / "ProbeActivity.java"), str(android_jar), str(classes), mode]
            result = run_quiet(args)
            if result.returncode != 0 or result.stderr:
                print("RESULT experiment=failed reason=collector_execution")
                return 6
            raw_lines = result.stdout.splitlines()
            if not raw_lines or HEADER.fullmatch(raw_lines[0]) is None:
                print("RESULT experiment=failed reason=invalid_sanitized_summary")
                return 7
            index = 1
            candidate_lines = []
            if case == "baseline":
                candidate_lines = raw_lines[index:index + 3]
                if len(candidate_lines) != 3 or [CANDIDATE.fullmatch(x).group(1)
                        if CANDIDATE.fullmatch(x) else None for x in candidate_lines] != ["c1", "c2", "c3"]:
                    print("RESULT experiment=failed reason=invalid_candidate_result")
                    return 8
                index += 3
            rows = raw_lines[index:]
            header_match = HEADER.fullmatch(raw_lines[0])
            visible_count = int(header_match.group(3))
            total_count = count_value(header_match.group(2))
            suppressed_count = count_value(header_match.group(4))
            if len(rows) != visible_count or len(rows) > 24:
                print("RESULT experiment=failed reason=invalid_visible_count")
                return 9
            if total_count != 25 and total_count != visible_count + suppressed_count:
                print("RESULT experiment=failed reason=invalid_diagnostic_count")
                return 9
            if total_count == 25 and visible_count + suppressed_count < 25:
                print("RESULT experiment=failed reason=invalid_diagnostic_count")
                return 9
            safe_sources = {
                "ProbeInstrumentation.java": sources / "ProbeInstrumentation.java",
                "ProbeActivity.java": sources / "ProbeActivity.java",
            }
            for row in rows:
                match = ROW.fullmatch(row)
                if match is None:
                    print("RESULT experiment=failed reason=invalid_sanitized_row")
                    return 10
                label, line_text, column_text, _category = match.groups()
                source_lines = safe_sources[label].read_text(encoding="utf-8").splitlines()
                line_number, column_number = int(line_text), int(column_text)
                if line_number > len(source_lines) or column_number > len(source_lines[line_number - 1]):
                    print("RESULT experiment=failed reason=out_of_range_position")
                    return 11
            allowed_output = [raw_lines[0], *candidate_lines, *rows]
            for forbidden in (str(HERE.parent.parent), "compiler.err.", "cannot find symbol",
                              "ActivityManager", "FLAG_PRIVATE", "PRIVATE_SENTINEL", "::error",
                              "LambdaMetafactory", "dismiss", "p::"):
                if any(forbidden in line for line in allowed_output):
                    print("RESULT experiment=failed reason=output_not_sanitized")
                    return 12
            safe_cases.append((case, raw_lines[0], candidate_lines, rows))

        # Publish only after both compiler runs passed strict format/source-position validation.
        annotations = []
        for case, header_line, candidate_lines, rows in safe_cases:
            annotations.append(f"::notice title=Javac differential case::RESULT case={case}")
            header = HEADER.fullmatch(header_line)
            level = "warning" if header.group(1) == "failed" else "notice"
            annotations.append(f"::{level} title=Sanitized javac result::{header_line}")
            annotations.extend(f"::notice title=Fixed diagnostic candidate::{line}" for line in candidate_lines)
            annotations.extend(f"::notice title=Sanitized javac diagnostic::{row}" for row in rows)
        for annotation in annotations:
            print(annotation)
        safe_summary = ["# Real Android javac differential compile-only", "", "RESULT experiment=passed"]
        safe_summary.extend(line for case, header, candidates, rows in safe_cases
                            for line in (f"RESULT case={case}", header, *candidates, *rows))
        summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
        if summary_path:
            with open(summary_path, "a", encoding="ascii") as summary:
                summary.write("\n".join(safe_summary) + "\n")
        print("RESULT experiment=passed")
        for case, header, candidates, rows in safe_cases:
            print(f"RESULT case={case}")
            print(header)
            for line in (*candidates, *rows):
                print(line)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
