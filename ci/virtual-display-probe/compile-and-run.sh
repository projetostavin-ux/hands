#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SOURCE="$ROOT/ProbeInstrumentation.java"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
BUILD="${RUNNER_TEMP:-/tmp}/vd-probe-diagnostics"
ANDROID_JAR="$SDK/platforms/android-31/android.jar"
[[ -s "$ANDROID_JAR" ]] || { echo "RESULT probe=not_run sdk_api31=missing"; exit 2; }
# Keep the Presentation cleanup call explicit for javac against public API 31 stubs.
python3 - "$SOURCE" <<PY
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
old = "try { runOnMainSync(p::dismiss); }"
new = "try { runOnMainSync(new Runnable() { @Override public void run() { p.dismiss(); } }); }"
if old not in s:
    raise SystemExit("expected cleanup expression not found; refusing an unexpected source edit")
p.write_text(s.replace(old, new, 1))
PY
mkdir -p "$BUILD/classes"
if ! javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR" -d "$BUILD/classes" "$SOURCE" 2>"$BUILD/javac.log"; then
  echo "Sanitized complete javac diagnostics (API 31 public stubs):"
  sed -E \
    -e "s#${GITHUB_WORKSPACE:-/nonexistent}/##g" \
    -e "s#${SDK}/#<android-sdk>/#g" \
    -e "s#${RUNNER_TEMP:-/tmp}/#<runner-temp>/#g" \
    -e "s/(gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})/<redacted-token>/g" \
    -e "s/AKIA[0-9A-Z]{16}/<redacted-key>/g" \
    -e "s/((password|passwd|token|secret|api[_-]?key)[[:space:]]*[:=][[:space:]]*)[^[:space:]]+/\1<redacted>/Ig" \
    "$BUILD/javac.log"
  exit 3
fi
bash "$ROOT/run-probe.sh"
