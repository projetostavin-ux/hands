#!/usr/bin/env bash
set -euo pipefail
ROOT="$GITHUB_WORKSPACE"
SRC="$ROOT/ci/virtual-display-probe/ProbeInstrumentation.java"
MANIFEST="$ROOT/ci/virtual-display-probe/AndroidManifest.xml"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
BUILD="${RUNNER_TEMP:-/tmp}/vdprobe-diagnostics"
phase=environment
trap 'rc=$?; if [[ "$rc" -ne 0 ]]; then echo "RESULT stage=$phase rc=$rc reason=tool_failure"; fi' ERR
mkdir -p "$BUILD/classes"
if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then
  echo 'RESULT stage=environment rc=2 reason=android_sdk_api31_missing'
  exit 2
fi
phase=source_prepare
python3 - "$SRC" "$MANIFEST" <<'PY'
from pathlib import Path
from xml.etree import ElementTree as ET
import re, sys
source, manifest = map(Path, sys.argv[1:])
try:
    text = source.read_text()
    root = ET.fromstring(manifest.read_text())
    ns = '{http://schemas.android.com/apk/res/android}'
    matches = [a for a in root.findall('./application/activity')
               if a.get(ns + 'name') == '.ProbeActivity']
    if len(matches) != 1 or matches[0].get(ns + 'allowEmbedded') != 'true':
        raise ValueError()
    # The API-31 public SDK omits FLAG_ALLOW_EMBEDDED. Report the declared
    # manifest attribute, not an internal ActivityInfo flag/API.
    text, n = re.subn(r'embedded\s*=\s*\(\s*info\.flags\s*&\s*ActivityInfo\.FLAG_ALLOW_EMBEDDED\s*\)\s*!=\s*0\s*\?\s*"yes"\s*:\s*"no"\s*;', 'embedded="yes";', text)
    if n != 1 or 'ActivityInfo.FLAG_ALLOW_EMBEDDED' in text:
        raise ValueError()
    text, n = re.subn(r'"activity_allow_embedded="', '"manifest_allow_embedded="', text)
    if n != 1:
        raise ValueError()
    event = re.compile(r'if\s*\(\s*!\s*r\.events\.contains\(event\)\s*\)\s*r\.events\.add\(event\)\s*;')
    replacement = "if(r.events.indexOf(event)<0){if(r.events.length()>0)r.events.append(',');r.events.append(event);}"
    text, n = event.subn(replacement, text)
    if n != 1:
        raise ValueError()
    source.write_text(text)
except Exception:
    print('RESULT stage=source_prepare rc=2 reason=source_transform_mismatch')
    sys.exit(2)
PY
phase=javac
LOG="$BUILD/javac.log"
set +e
javac -source 8 -target 8 -bootclasspath "$SDK/platforms/android-31/android.jar" \
  -d "$BUILD/classes" "$SRC" "$ROOT/ci/virtual-display-probe/ProbeActivity.java" 2>"$LOG"
JAVAC_RC=$?
set -e
if [[ "$JAVAC_RC" -ne 0 ]]; then
  python3 - "$LOG" "$JAVAC_RC" <<'PY'
from pathlib import Path
import re, sys
s = Path(sys.argv[1]).read_text(errors='replace')
rc = int(sys.argv[2])
if 'cannot find symbol' in s: kind = 'javac_symbol'
elif 'does not exist' in s: kind = 'javac_missing_type'
elif 'incompatible types' in s: kind = 'javac_type_mismatch'
elif 'expected' in s or 'illegal start' in s: kind = 'javac_syntax'
else: kind = 'javac_other'
count = min(99, len(re.findall(r'\berror:\s', s)))
print('RESULT stage=javac rc=%d class=%s errors=%d' % (rc, kind, count))
PY
  exit 3
fi
phase=probe
bash "$ROOT/ci/virtual-display-probe/run-probe.sh"
