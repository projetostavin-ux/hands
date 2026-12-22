#!/usr/bin/env bash
# Only for the disposable CI emulator. Preserve the underlying result and report
# fixed, non-sensitive error categories; never turn a failure into a success.
set -uo pipefail
log="${RUNNER_TEMP:?RUNNER_TEMP is required}/hands12-synthetic-lab.log"
set +e
ANDROID_SERIAL=emulator-5554 bash run-api31-emulator-test.sh '-Pandroid.testInstrumentationRunnerArguments.class=lab.hands12.isolation.PermissionPolicyDiagnosticTest' 2>&1 | tee "$log"
codes=("${PIPESTATUS[@]}")
set -e
if (( codes[0] != 0 || codes[1] != 0 )); then
  python3 diagnose-lab.py "$log" || printf '%s\n' '::error title=Hands12 lab::Diagnóstico não pôde ser produzido'
  exit 1
fi
