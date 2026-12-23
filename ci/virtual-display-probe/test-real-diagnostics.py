#!/usr/bin/env python3
"""Synthetic tests for real wrapper diagnostics; no Android build/device needed."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
COMPILE = HERE / "compile-and-run.sh"
RUN_PROBE = HERE / "run-probe.sh"
FACTS = ("feature_secondary=yes permission_activity_embedding=granted "
         "manifest_allow_embedded=yes process_uid_matches_app=yes display_flags=0")
REPORT = ("created=yes private=yes display_id=2 presentation_shown=yes "
          "preflight_before=allowed preflight_after=allowed "
          "launch=secondary_lifecycle_verified primary_events=created,resumed "
          "primary_focus_before=yes primary_focus_after=yes "
          "secondary_events=created,resumed secondary_display=2 secondary_task=7 "
          "error=none scope=synthetic_own_activity_no_input_no_privileged_api")


def executable(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("#!/bin/bash\n" + text, encoding="utf-8")
    path.chmod(0o755)


class RealDiagnosticsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="vdprobe-real-test-")
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.repo = self.base / "repo"
        self.ci = self.repo / "ci" / "virtual-display-probe"
        self.ci.mkdir(parents=True)
        for name in ("compile-and-run.sh", "sanitized-run.sh", "javac-symbol-diagnostic.py",
                     "run-probe.sh", "ProbeInstrumentation.java", "ProbeActivity.java",
                     "AndroidManifest.xml"):
            shutil.copy2(HERE / name, self.ci / name)
        self.temp = self.base / "runner-temp"
        self.temp.mkdir()
        self.bin = self.base / "bin"
        self.bin.mkdir()
        self.sdk = self.base / "sdk"
        (self.sdk / "platforms" / "android-31").mkdir(parents=True)
        (self.sdk / "platforms" / "android-31" / "android.jar").write_bytes(b"fake android jar")
        self.env = os.environ.copy()
        self.env.update({
            "GITHUB_WORKSPACE": str(self.repo), "RUNNER_TEMP": str(self.temp),
            "ANDROID_HOME": str(self.sdk), "ANDROID_SDK_ROOT": str(self.sdk),
            "VDPROBE_STATUS_FILE": str(self.temp / "status"),
            "GITHUB_STEP_SUMMARY": str(self.temp / "summary"),
            "PATH": str(self.bin) + os.pathsep + os.environ.get("PATH", ""),
            "PYTHONDONTWRITEBYTECODE": "1",
        })
        executable(self.bin / "find", 'if [[ "${FAKE_FIND_FAIL:-0}" == 1 ]]; then exit 9; fi\nexec /usr/bin/find "$@"\n')

    def add_build_tools(self):
        bt = self.sdk / "build-tools" / "35.0.0"
        bt.mkdir(parents=True, exist_ok=True)
        for tool in ("aapt", "d8", "apksigner"):
            executable(bt / tool, "exit 0\n")
        return bt

    def run_script(self, script, extra=None):
        env = self.env.copy()
        env.update(extra or {})
        return subprocess.run(["/bin/bash", str(script)], env=env, text=True,
                              capture_output=True, timeout=15)

    def status(self):
        path = self.temp / "status"
        return path.read_text() if path.exists() else ""

    def test_compile_missing_build_tools_reports_detail(self):
        proc = self.run_script(self.ci / "compile-and-run.sh")
        self.assertEqual(proc.returncode, 2)
        self.assertEqual(self.status(), "stage=environment rc=2 reason=build_tools_missing detail=build_tools_missing\n")

    def test_compile_find_failure_under_pipefail_is_classified(self):
        (self.sdk / "build-tools").mkdir()
        proc = self.run_script(self.ci / "compile-and-run.sh", {"FAKE_FIND_FAIL": "1"})
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertEqual(self.status(), "stage=environment rc=2 reason=build_tools_missing detail=build_tools_missing\n")

    def test_compile_transform_mismatch_has_specific_diagnostic(self):
        self.add_build_tools()
        manifest = self.ci / "AndroidManifest.xml"
        manifest.write_text(manifest.read_text().replace('android:allowEmbedded="true"',
                                                        'android:allowEmbedded="false"'))
        proc = self.run_script(self.ci / "compile-and-run.sh")
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertEqual(self.status(), "stage=source_prepare rc=2 reason=source_transform_mismatch detail=source_transform_mismatch\n")

    def test_sanitized_javac_symbols_end_to_end_allowlist_and_unknown(self):
        self.add_build_tools()
        diagnostic = (
            "/private/PRIVATE_PATH_SENTINEL/ProbeInstrumentation.java:417: error: cannot find symbol\n"
            "  symbol: method isActivityStartAllowedOnDisplay(Context,int,Intent)\n"
            "  location: variable am of type ActivityManager\n"
            "  symbol: variable FLAG_PRIVATE\n"
            "  symbol: method hasSystemFeature(String)\n"
            "  symbol: variable PRIVATE_SENTINEL_9f4d3a\n"
        )
        executable(self.bin / "javac", "cat >&2 <<'DIAG'\n" + diagnostic + "DIAG\nexit 1\n")

        proc = self.run_script(self.ci / "sanitized-run.sh")
        import runpy
        symbol_codes = runpy.run_path(str(self.ci / "javac-symbol-diagnostic.py"))["SYMBOL_CODES"]
        safe_code = symbol_codes["hasSystemFeature"]
        expected = ("stage=compilation rc=3 reason=javac_symbol "
                    "detail=javac_symbol_activity_start_allowed_on_display_and_private_display_flag_and_"
                    + safe_code + "_and_unknown")
        state = (self.temp / "vdprobe-sanitized-state").read_text()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(state, expected + "\n", proc.stdout + proc.stderr)
        self.assertIn("RESULT " + expected, proc.stdout)
        for secret in ("PRIVATE_PATH_SENTINEL", "PRIVATE_SENTINEL_9f4d3a", "hasSystemFeature", ":417", "ActivityManager"):
            self.assertNotIn(secret, proc.stdout + proc.stderr + state)
        self.assertFalse((self.temp / "vdprobe-private-output").exists())
        self.assertFalse((self.temp / "vdprobe-phase-status").exists())
        self.assertFalse((self.temp / "vdprobe-diagnostics" / "javac.log").exists())

    def test_sanitized_second_compile_uses_allowlist_and_cleans_raw_log(self):
        self.add_build_tools()
        counter = self.temp / "javac-count"
        diagnostic = (
            "/private/SECOND_PATH_SENTINEL/ProbeInstrumentation.java:902: error: cannot find symbol\n"
            "  symbol: method setLaunchDisplayId(int)\n"
            "  location: variable options of type ActivityOptions\n"
            "  symbol: variable SECOND_SENTINEL_7c21\n"
        )
        javac = (
            f"count=0; [[ ! -f {str(counter)!r} ]] || count=$(< {str(counter)!r}); "
            f"count=$((count+1)); printf '%s' \"$count\" > {str(counter)!r}; "
            "if [[ $count -eq 1 ]]; then exit 0; fi\n"
            "cat >&2 <<'DIAG'\n" + diagnostic + "DIAG\nexit 1\n"
        )
        executable(self.bin / "javac", javac)

        proc = self.run_script(self.ci / "sanitized-run.sh")
        state = (self.temp / "vdprobe-sanitized-state").read_text()
        expected = ("stage=compilation rc=3 reason=javac_symbol "
                    "detail=javac_symbol_launch_display_id_and_unknown")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(counter.read_text(), "2")
        self.assertEqual(state, expected + "\n", proc.stdout + proc.stderr)
        self.assertIn("RESULT " + expected, proc.stdout)
        for secret in ("SECOND_PATH_SENTINEL", "SECOND_SENTINEL_7c21", ":902", "ActivityOptions"):
            self.assertNotIn(secret, proc.stdout + proc.stderr + state)
        self.assertFalse((self.temp / "vd-probe-build" / "javac.log").exists())
        self.assertFalse((self.temp / "vdprobe-private-output").exists())
        self.assertFalse((self.temp / "vdprobe-phase-status").exists())

    def test_compile_passes_transform_then_probe_stub(self):
        self.add_build_tools()
        executable(self.bin / "javac", "exit 0\n")
        fake_bash = self.bin / "bash"
        fake_bash.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        fake_bash.chmod(0o755)
        proc = self.run_script(self.ci / "compile-and-run.sh")
        self.assertEqual(proc.returncode, 0, proc.stderr + self.status())
        self.assertFalse((self.temp / "status").exists())

    def configure_run_probe_tools(self, adb_rc, signal, include_report=True):
        self.add_build_tools()
        for tool in ("aapt", "d8", "apksigner"):
            executable(self.sdk / "build-tools" / "35.0.0" / tool, "exit 0\n")
        executable(self.bin / "javac", "exit 0\n")
        executable(self.bin / "jar", 'touch "$2"\nexit 0\n')
        executable(self.bin / "keytool", "exit 0\n")
        executable(self.bin / "timeout", 'shift\n"$@"\nexit $?\n')
        output = []
        if include_report:
            output.append(f"printf '%s\\n' 'INSTRUMENTATION_RESULT: probe={REPORT}'")
            output.append(f"printf '%s\\n' 'INSTRUMENTATION_RESULT: runtime_facts={FACTS}'")
        if signal:
            output.append(f"printf '%s\\n' {signal!r} >&2")
        output.append(f"exit {adb_rc}")
        adb_script = "case \"$1\" in\n  install|logcat) exit 0 ;;\n  shell)\n" + "\n".join("    " + line for line in output) + "\n    ;;\nesac\nexit 0\n"
        executable(self.bin / "adb", adb_script)

    def test_run_probe_nonzero_with_report_classifies_signal_and_preserves_rc(self):
        self.configure_run_probe_tools(17, "Permission Denial while launching probe", True)
        proc = self.run_script(self.ci / "run-probe.sh")
        self.assertEqual(proc.returncode, 17, proc.stderr)
        self.assertEqual(self.status(), "stage=instrumentation rc=17 reason=instrumentation_failure detail=permission_denial\n")

    def test_run_probe_nonzero_without_report_classifies_signal_and_preserves_rc(self):
        self.configure_run_probe_tools(23, "Process org.probe has died", False)
        proc = self.run_script(self.ci / "run-probe.sh")
        self.assertEqual(proc.returncode, 23, proc.stderr)
        self.assertEqual(self.status(), "stage=instrumentation rc=23 reason=instrumentation_failure detail=process_crash\n")

    def test_run_probe_nonzero_timeout_is_classified_even_with_report(self):
        self.configure_run_probe_tools(124, "", True)
        proc = self.run_script(self.ci / "run-probe.sh")
        self.assertEqual(proc.returncode, 124, proc.stderr)
        self.assertEqual(self.status(), "stage=instrumentation rc=124 reason=instrumentation_failure detail=timeout\n")

    def test_run_probe_missing_build_tools_reports_detail(self):
        proc = self.run_script(self.ci / "run-probe.sh")
        self.assertEqual(proc.returncode, 2)
        self.assertEqual(self.status(), "stage=environment rc=2 reason=build_tools_missing detail=build_tools_missing\n")

    def test_run_probe_find_failure_under_pipefail_is_classified(self):
        (self.sdk / "build-tools").mkdir()
        proc = self.run_script(self.ci / "run-probe.sh", {"FAKE_FIND_FAIL": "1"})
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertEqual(self.status(), "stage=environment rc=2 reason=build_tools_missing detail=build_tools_missing\n")


if __name__ == "__main__":
    unittest.main(verbosity=2)
