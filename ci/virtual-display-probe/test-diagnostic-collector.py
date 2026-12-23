#!/usr/bin/env python3
"""JDK-only security and behavior checks for the synthetic DiagnosticCollector probe."""
from collections import Counter
from pathlib import Path
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
JAVA_SOURCE = HERE / "JavacDiagnosticCollectorProbe.java"
EXPECTED = Counter({
    "source=Probe.java line=2 category=ERROR": 2,
    "source=ProbeAux.java line=2 category=ERROR": 1,
})


class DiagnosticCollectorTests(unittest.TestCase):
    def test_fixed_sources_bounded_lines_fixed_categories_and_multiple_errors(self):
        with tempfile.TemporaryDirectory(prefix="javac-diagnostic-collector-") as td:
            classes = Path(td) / "classes"
            classes.mkdir()
            compiled = subprocess.run(
                ["javac", "-proc:none", "-d", str(classes), str(JAVA_SOURCE)],
                capture_output=True, text=True, timeout=45,
            )
            self.assertEqual(compiled.returncode, 0, "fixed harness compilation failed")
            ran = subprocess.run(
                ["java", "-cp", str(classes), "JavacDiagnosticCollectorProbe"],
                capture_output=True, text=True, timeout=45,
            )
            self.assertEqual(ran.returncode, 0, "fixed diagnostic experiment failed")
            self.assertEqual(ran.stderr, "")
            lines = ran.stdout.splitlines()
            self.assertEqual(lines[0], "PASS diagnostics=3")
            self.assertEqual(Counter(lines[1:]), EXPECTED)
            output = ran.stdout + ran.stderr
            for secret in ("MissingOne", "MissingTwo", "MissingThree", "ATTACK", "::error", "javac."):
                self.assertNotIn(secret, output)
            self.assertTrue(all(line in {
                "PASS diagnostics=3",
                "source=Probe.java line=2 category=ERROR",
                "source=ProbeAux.java line=2 category=ERROR",
            } for line in lines))


if __name__ == "__main__":
    unittest.main(verbosity=2)
