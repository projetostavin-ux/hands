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
replacements.append(("if (!r.events.contains(event)) r.events.add(event);", "if (r.events.indexOf(event) < 0) {\n            if (r.events.length() > 0) r.events.append(',');\n            r.events.append(event);\n        }"))
for old,new in replacements:
    if old not in s: raise SystemExit('Expected Java construct not found; aborting closed')
    s=s.replace(old,new,1)
p.write_text(s)
PY
LOG="$BUILD/javac.log"
if ! javac -source 8 -target 8 -bootclasspath "$SDK/platforms/android-31/android.jar" -d "$BUILD/classes" "$SRC" "$ROOT/ci/virtual-display-probe/ProbeActivity.java" 2>"$LOG"; then
  python3 - "$LOG" "$ROOT" "$SDK" <<'PY'
from pathlib import Path
import re,sys
s=Path(sys.argv[1]).read_text()
if not s.strip(): raise SystemExit('javac produced no diagnostics; refusing opaque failure')
for root in sys.argv[2:]: s=s.replace(root+'/', '')
s=re.sub(r'(?i)(gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16})','[REDACTED]',s)
for line in s.splitlines():
    line=line.replace('%','%25').replace('\r','%0D')
    print('::error title=Sanitized javac diagnostic::'+line)
PY
  exit 3
fi
bash "$ROOT/ci/virtual-display-probe/run-probe.sh"
