#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC="$ROOT/ci/virtual-display-probe/ProbeInstrumentation.java"
MANIFEST="$ROOT/ci/virtual-display-probe/AndroidManifest.xml"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
BUILD="${RUNNER_TEMP:-/tmp}/vdprobe-diagnostics"
phase=environment
detail=none
status_file="${VDPROBE_STATUS_FILE:-${RUNNER_TEMP:-/tmp}/vdprobe-phase-status}"
record_failure() {
  local rc="$1" reason="tool_failure"
  case "$phase:$detail" in
    environment:android_sdk_api31_missing) reason=android_sdk_api31_missing ;;
    environment:build_tools_missing) reason=build_tools_missing ;;
    environment:lambda_stubs_missing) reason=lambda_stubs_missing ;;
    environment:invalid_compile_only_mode) reason=invalid_compile_only_mode ;;
    source_prepare:source_transform_mismatch) reason=source_transform_mismatch ;;
    compilation:javac_symbol|compilation:javac_symbol_*) reason=javac_symbol ;;
    compilation:javac_missing_type) reason=javac_missing_type ;;
    compilation:javac_type_mismatch) reason=javac_type_mismatch ;;
    compilation:javac_syntax) reason=javac_syntax ;;
    compilation:javac_other) reason=javac_other ;;
  esac
  [[ "$rc" =~ ^[0-9]+$ ]] || rc=1
  (( rc <= 255 )) || rc=255
  (( rc != 0 )) || rc=1
  printf 'stage=%s rc=%s reason=%s detail=%s\n' "$phase" "$rc" "$reason" "$detail" > "$status_file"
}
on_exit() {
  local rc=$?
  if (( rc != 0 )); then
    if [[ "$phase" == probe && -s "$status_file" ]]; then return; fi
    record_failure "$rc"
  fi
}
trap on_exit EXIT
COMPILE_ONLY="${VDPROBE_COMPILE_ONLY:-0}"
if [[ "$COMPILE_ONLY" != 0 && "$COMPILE_ONLY" != 1 ]]; then
  detail=invalid_compile_only_mode
  exit 2
fi
mkdir -p "$BUILD/classes"
if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then
  detail=android_sdk_api31_missing
  echo 'RESULT stage=environment rc=2 reason=android_sdk_api31_missing'
  exit 2
fi
phase=environment
detail=none
BT=""
if [[ -d "$SDK/build-tools" ]]; then
  # A missing/inaccessible build-tools directory makes find fail. Keep that
  # failure inside the conditional so pipefail cannot bypass classification.
  if ! BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | sort -V | tail -n 1)"; then
    BT=""
  fi
fi
LAMBDA_STUBS="$BT/core-lambda-stubs.jar"
if [[ -z "$BT" || ! -s "$LAMBDA_STUBS" ]]; then detail=lambda_stubs_missing; exit 2; fi
if [[ "$COMPILE_ONLY" != 1 ]]; then
  for tool in aapt d8 apksigner; do
    if [[ -z "$BT" || ! -x "$BT/$tool" ]]; then detail=build_tools_missing; exit 2; fi
  done
fi
phase=source_prepare
detail=none
if ! python3 - "$SRC" "$MANIFEST" <<'PY'
from pathlib import Path
from xml.etree import ElementTree as ET
import re, sys
source, manifest = map(Path, sys.argv[1:])
try:
    text = source.read_text()
    root = ET.fromstring(manifest.read_text())
    ns = "{http://schemas.android.com/apk/res/android}"
    matches = [a for a in root.findall("./application/activity") if a.get(ns + "name") == ".ProbeActivity"]
    if len(matches) != 1 or matches[0].get(ns + "allowEmbedded") != "true": raise ValueError()
    text, n = re.subn(r'embedded\s*=\s*\(\s*info\.flags\s*&\s*ActivityInfo\.FLAG_ALLOW_EMBEDDED\s*\)\s*!=\s*0\s*\?\s*"yes"\s*:\s*"no"\s*;', 'embedded="yes";', text)
    if n != 1 or "ActivityInfo.FLAG_ALLOW_EMBEDDED" in text: raise ValueError()
    text, n = re.subn("activity_allow_embedded=", "manifest_allow_embedded=", text)
    if n != 1: raise ValueError()
    event = re.compile(r"if\s*\(\s*!\s*r\.events\.contains\(event\)\s*\)\s*r\.events\.add\(event\)\s*;")
    replacement = "if(r.events.indexOf(event)<0){if(r.events.length()>0)r.events.append((char)44);r.events.append(event);}"
    text, n = event.subn(replacement, text)
    if n != 1: raise ValueError()
    source.write_text(text)
except Exception:
    sys.exit(2)
PY
then
  detail=source_transform_mismatch
  exit 2
fi
phase=compilation
detail=none
if ! javac -source 8 -target 8 -bootclasspath "$SDK/platforms/android-31/android.jar:$LAMBDA_STUBS" -d "$BUILD/classes" "$SRC" "$ROOT/ci/virtual-display-probe/ProbeActivity.java" 2>"$BUILD/javac.log"; then
  detail="$(python3 - "$BUILD/javac.log" "$ROOT/ci/virtual-display-probe/javac-symbol-diagnostic.py" <<'PY'
from pathlib import Path
import runpy, sys
s=Path(sys.argv[1]).read_text(errors='replace')
if 'cannot find symbol' in s:
    namespace=runpy.run_path(sys.argv[2])
    print(namespace['classify_text'](s))
elif 'does not exist' in s: print('javac_missing_type')
elif 'incompatible types' in s: print('javac_type_mismatch')
elif 'expected' in s or 'illegal start' in s: print('javac_syntax')
else: print('javac_other')
PY
)"
  rm -f "$BUILD/javac.log"
  exit 3
fi
rm -f "$BUILD/javac.log"
if [[ "$COMPILE_ONLY" == 1 ]]; then
  printf '%s\n' 'RESULT stage=compilation rc=0 mode=compile_only'
  exit 0
fi
phase=probe
detail=none
set +e
bash "$ROOT/ci/virtual-display-probe/run-probe.sh"
rc=$?
set -e
exit "$rc"
