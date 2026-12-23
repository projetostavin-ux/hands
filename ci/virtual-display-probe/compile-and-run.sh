#!/usr/bin/env bash
set -euo pipefail
ROOT="$GITHUB_WORKSPACE"
SRC="$ROOT/ci/virtual-display-probe/ProbeInstrumentation.java"
SDK="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
BUILD="${RUNNER_TEMP:-/tmp}/vdprobe-diagnostics"
mkdir -p "$BUILD/classes"
python3 - "$SRC" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text()
replacements = [
('runOnMainSync(p::dismiss);','runOnMainSync(new Runnable() { @Override public void run() { p.dismiss(); } });'),
('p.getWindow().getDecorView().post(() -> visible.set(p.isShowing()\n                        && p.getWindow().getDecorView().isAttachedToWindow()\n                        && p.getWindow().getDecorView().getVisibility() == View.VISIBLE));','p.getWindow().getDecorView().post(new Runnable() {\n                    @Override public void run() {\n                        visible.set(p.isShowing()\n                                && p.getWindow().getDecorView().isAttachedToWindow()\n                                && p.getWindow().getDecorView().getVisibility() == View.VISIBLE);\n                    }\n                });')]
for old,new in replacements:
    if old not in s: raise SystemExit('Expected Java construct not found; aborting closed')
    s=s.replace(old,new,1)
p.write_text(s)
PY
LOG="$BUILD/javac.log"
if ! javac -source 8 -target 8 -bootclasspath "$SDK/platforms/android-31/android.jar" -d "$BUILD/classes" "$SRC" 2>"$LOG"; then
  sed -E -e "s#${GITHUB_WORKSPACE}/##g" -e "s#${SDK}/#<android-sdk>/#g" -e 's/(gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})/[REDACTED_TOKEN]/g' -e 's/(AKIA[0-9A-Z]{16})/[REDACTED_KEY]/g' "$LOG" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
  exit 3
fi
bash "$ROOT/ci/virtual-display-probe/run-probe.sh"
