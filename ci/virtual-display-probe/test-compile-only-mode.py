#!/usr/bin/env python3
"""Synthetic guard tests for compile-only paths; no Android runtime is launched."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile

SOURCE_DIR = Path(__file__).resolve().parent
SCRIPTS = ("compile-and-run.sh", "run-probe.sh")


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def make_case(base, script, with_stub=True):
    case = base / (script.removesuffix(".sh") + ("-stub" if with_stub else "-missing"))
    case.mkdir(parents=True)
    probe = case / "ci/virtual-display-probe"
    shutil.copytree(SOURCE_DIR, probe, ignore=shutil.ignore_patterns("test-*.py", "__pycache__"))
    sdk = case / "sdk"
    (sdk / "platforms/android-31").mkdir(parents=True)
    (sdk / "platforms/android-31/android.jar").write_bytes(b"fake-android-api31")
    bt = sdk / "build-tools/35.0.0"
    bt.mkdir(parents=True)
    if with_stub:
        (bt / "core-lambda-stubs.jar").write_bytes(b"fake-lambda-stubs")

    mockbin = case / "mockbin"
    mockbin.mkdir()
    (mockbin / "javac").write_text(
        "#!/usr/bin/env python3\n"
        "import os, sys\n"
        "args=sys.argv[1:]\n"
        "open(os.environ['MOCK_JAVAC_ARGS'],'w').write('\\n'.join(args))\n"
        "raise SystemExit(0)\n"
    )
    (mockbin / "javac").chmod(0o755)
    forbidden = case / "forbidden-called"
    for command in ("adb", "jar", "keytool"):
        wrapper = mockbin / command
        wrapper.write_text("#!/usr/bin/env bash\nprintf '%s\\n' '" + command + "' >> \"$MOCK_FORBIDDEN\"\nexit 91\n")
        wrapper.chmod(0o755)
    for command in ("aapt", "d8", "apksigner"):
        wrapper = bt / command
        wrapper.write_text("#!/usr/bin/env bash\nprintf '%s\\n' '" + command + "' >> \"$MOCK_FORBIDDEN\"\nexit 91\n")
        wrapper.chmod(0o755)

    status = case / "status.txt"
    env = os.environ.copy()
    env.update({
        "ANDROID_HOME": str(sdk),
        "ANDROID_SDK_ROOT": str(sdk),
        "GITHUB_WORKSPACE": str(case),
        "RUNNER_TEMP": str(case / "tmp"),
        "VDPROBE_STATUS_FILE": str(status),
        "VDPROBE_COMPILE_ONLY": "1",
        "MOCK_JAVAC_ARGS": str(case / "javac-args.txt"),
        "MOCK_FORBIDDEN": str(forbidden),
        "PATH": str(mockbin) + os.pathsep + os.environ.get("PATH", ""),
    })
    (case / "tmp").mkdir()
    entry = probe / script
    return case, entry, env, status, forbidden


def run_success(base, script):
    case, entry, env, _, forbidden = make_case(base, script, True)
    result = subprocess.run(["bash", str(entry)], env=env, text=True, capture_output=True, timeout=20)
    require(result.returncode == 0, f"{script}: compile-only returned {result.returncode}")
    require("RESULT stage=compilation rc=0 mode=compile_only" in result.stdout, f"{script}: missing sanitized success marker")
    args = Path(env["MOCK_JAVAC_ARGS"]).read_text().splitlines()
    require(args[args.index("-source") + 1] == "8" and args[args.index("-target") + 1] == "8", f"{script}: Java source/target changed")
    boot = args[args.index("-bootclasspath") + 1]
    expected = env["ANDROID_HOME"] + "/platforms/android-31/android.jar:" + env["ANDROID_HOME"] + "/build-tools/35.0.0/core-lambda-stubs.jar"
    require(boot == expected, f"{script}: bootclasspath does not contain matching lambda stubs")
    require(not forbidden.exists(), f"{script}: runtime/packaging command was invoked")
    return case


def run_missing_stub(base, script):
    _, entry, env, status, forbidden = make_case(base, script, False)
    result = subprocess.run(["bash", str(entry)], env=env, text=True, capture_output=True, timeout=20)
    require(result.returncode != 0, f"{script}: missing lambda stub unexpectedly passed")
    require(status.exists(), f"{script}: missing-stub status was not recorded")
    line = status.read_text().strip()
    require("stage=environment" in line and "reason=lambda_stubs_missing" in line, f"{script}: missing stub was not classified fail-closed")
    require(not Path(env["MOCK_JAVAC_ARGS"]).exists(), f"{script}: javac ran without the required stub")
    require(not forbidden.exists(), f"{script}: runtime/packaging command was invoked")


def main():
    with tempfile.TemporaryDirectory(prefix="vdprobe-compile-only-") as temp:
        base = Path(temp)
        for script in SCRIPTS:
            run_success(base, script)
            run_missing_stub(base, script)
            print(f"PASS {script}: compile-only + fail-closed stub check")


if __name__ == "__main__":
    main()
