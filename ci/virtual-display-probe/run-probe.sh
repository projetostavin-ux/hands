#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
TMP="${RUNNER_TEMP:-/tmp}"
BUILD="$TMP/vd-probe-build"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
PACKAGE="org.projetostavin.vdprobe"
phase=environment
detail=none
reason=tool_failure
status_file="${VDPROBE_STATUS_FILE:-$TMP/vdprobe-phase-status}"
record_failure() {
  local rc="$1" r="$reason"
  case "$phase:$detail" in
    environment:android_sdk_api31_missing) r=android_sdk_api31_missing ;;
    environment:build_tools_missing) r=build_tools_missing ;;
    environment:lambda_stubs_missing) r=lambda_stubs_missing ;;
    environment:invalid_compile_only_mode) r=invalid_compile_only_mode ;;
    compilation:javac_symbol|compilation:javac_symbol_*) r=javac_symbol ;;
    compilation:javac_missing_type) r=javac_missing_type ;;
    compilation:javac_type_mismatch) r=javac_type_mismatch ;;
    compilation:javac_syntax) r=javac_syntax ;;
    compilation:javac_other) r=javac_other ;;
    instrumentation:*) r=instrumentation_failure ;;
    report:malformed_runtime_facts) r=malformed_runtime_facts ;;
    report:malformed_instrumentation_report) r=malformed_instrumentation_report ;;
    report:required_marker_missing) r=required_marker_missing ;;
    report:primary_focus_not_preserved) r=primary_focus_not_preserved ;;
    report:secondary_display_mismatch) r=secondary_display_mismatch ;;
    report:gate_or_lifecycle_mismatch) r=gate_or_lifecycle_mismatch ;;
  esac
  [[ "$rc" =~ ^[0-9]+$ ]] || rc=1
  (( rc <= 255 )) || rc=255
  (( rc != 0 )) || rc=1
  printf 'stage=%s rc=%s reason=%s detail=%s\n' "$phase" "$rc" "$r" "$detail" > "$status_file"
}
on_exit() {
  local rc=$?
  rm -f "$BUILD/javac.log"
  (( rc == 0 )) || record_failure "$rc"
}
trap on_exit EXIT
fail() { phase="$1"; reason="$2"; detail="$3"; exit "$4"; }
COMPILE_ONLY="${VDPROBE_COMPILE_ONLY:-0}"
if [[ "$COMPILE_ONLY" != 0 && "$COMPILE_ONLY" != 1 ]]; then
  fail environment invalid_compile_only_mode invalid_compile_only_mode 2
fi
mkdir -p "$BUILD/classes"
if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then
  fail environment android_sdk_api31_missing none 2
fi
ANDROID_JAR="$SDK/platforms/android-31/android.jar"
BT=""
if [[ -d "$SDK/build-tools" ]]; then
  # Keep find errors inside the conditional under pipefail, then report the
  # missing/unusable tools through the stable environment diagnostic.
  if ! BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | sort -V | tail -n 1)"; then
    BT=""
  fi
fi
for tool in aapt d8 apksigner; do
  if [[ "$COMPILE_ONLY" != 1 ]]; then
    [[ -n "$BT" && -x "$BT/$tool" ]] || fail environment build_tools_missing build_tools_missing 2
  fi
done
LAMBDA_STUBS="$BT/core-lambda-stubs.jar"
[[ -n "$BT" && -s "$LAMBDA_STUBS" ]] || fail environment lambda_stubs_missing lambda_stubs_missing 2
if [[ "$COMPILE_ONLY" != 1 ]]; then mkdir -p "$BUILD/dex"; fi

phase=packaging
detail=none
if [[ "$COMPILE_ONLY" != 1 ]]; then
  "$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$ANDROID_JAR" -F "$BUILD/unsigned.apk" >/dev/null 2>&1
fi
phase=compilation
detail=javac_other
if ! javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR:$LAMBDA_STUBS" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/ProbeActivity.java" 2>"$BUILD/javac.log"; then
  detail="$(python3 - "$BUILD/javac.log" "$ROOT/javac-symbol-diagnostic.py" <<'PY'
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
phase=packaging
detail=none
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" . >/dev/null 2>&1
"$BT/d8" --lib "$ANDROID_JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1
(cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null 2>&1)
phase=signing
detail=none
keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" -storepass android -keypass android -alias isolated-probe -dname 'CN=Isolated Presentation Activity Gate Probe' -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >/dev/null 2>&1
phase=installation
detail=none
adb install -t "$BUILD/probe.apk" >/dev/null 2>&1

phase=instrumentation
detail=unclassified_failure
adb logcat -b crash -c >/dev/null 2>&1 || true
set +e
OUT="$(timeout 120s adb shell am instrument -w "$PACKAGE/.ProbeInstrumentation" 2>"$BUILD/instrumentation.stderr")"
RC=$?
set -e
REPORT="$(printf '%s\n' "$OUT" | sed -n 's/^INSTRUMENTATION_RESULT: probe=//p' | head -n 1)"
FACTS="$(printf '%s\n' "$OUT" | sed -n 's/^INSTRUMENTATION_RESULT: runtime_facts=//p' | head -n 1)"
SIGNALS="$OUT$(cat "$BUILD/instrumentation.stderr" 2>/dev/null || true)"
# A nonzero am instrument status is an instrumentation failure even when it
# emitted parseable report lines. Classify diagnostics from both streams first.
if [[ "$RC" -ne 0 || -z "$REPORT" ]]; then
  if [[ "$RC" -eq 124 ]]; then detail=timeout
  elif grep -Eiq 'FATAL EXCEPTION: main|Exception in (onCreate|onStart)|AndroidRuntime.*FATAL EXCEPTION' <<< "$SIGNALS"; then detail=main_thread_exception
  elif grep -Eiq 'ClassNotFoundException|NoClassDefFoundError|Unable to find class|Class .* not found' <<< "$SIGNALS"; then detail=class_not_found
  elif grep -Eiq 'INSTRUMENTATION_FAILED:|Unable to find instrumentation|Instrumentation run failed|INSTRUMENTATION_ABORTED' <<< "$SIGNALS"; then detail=instrumentation_failure
  elif grep -Eiq 'Permission Denial|SecurityException' <<< "$SIGNALS"; then detail=permission_denial
  elif grep -Eiq 'FATAL EXCEPTION|Process .* has died|Process crashed' <<< "$SIGNALS"; then detail=process_crash
  elif [[ -z "$SIGNALS" ]]; then detail=no_output
  else detail=unclassified_failure; fi
  if [[ "$RC" -ne 0 ]]; then fail instrumentation instrumentation_failure "$detail" "$RC"; fi
  fail instrumentation instrumentation_failure "$detail" 4
fi

phase=report
detail=none
FACTS_REGEX='^feature_secondary=(yes|no|unknown) permission_activity_embedding=(granted|denied|unknown) manifest_allow_embedded=(yes|no|unknown) process_uid_matches_app=(yes|no|unknown) display_flags=(-1|[0-9]+)$'
if [[ ! "$FACTS" =~ $FACTS_REGEX ]]; then fail report malformed_runtime_facts none 5; fi
REGEX='^created=(yes|no) private=(yes|no) display_id=-?[0-9]+ presentation_shown=(yes|no) preflight_before=(allowed|denied|error|not_run) preflight_after=(allowed|denied|error|not_run) launch=(not_attempted|preflight_denied_abort|start_returned|secondary_lifecycle_verified|lifecycle_or_display_mismatch|security_denied|runtime_rejected) primary_events=[[:alnum:]_,+.-]+ primary_focus_before=(yes|no|unknown) primary_focus_after=(yes|no|unknown) secondary_events=[[:alnum:]_,+.-]+ secondary_display=-?[0-9]+ secondary_task=-?[0-9]+ error=[a-z_]+ scope=synthetic_own_activity_no_input_no_privileged_api$'
if [[ ! "$REPORT" =~ $REGEX ]]; then fail report malformed_instrumentation_report none 5; fi
printf 'RESULT %s\n' "$FACTS"
printf 'RESULT %s\n' "$REPORT"
printf 'RESULT instrumentation_exit=%s\n' "$RC"
# Only the outer sanitizer may publish report fields to the workflow summary.
if [[ "$RC" -ne 0 || "$REPORT" != *'created=yes'* || "$REPORT" != *'private=yes'* || "$REPORT" != *'presentation_shown=yes'* || "$REPORT" != *'preflight_before=allowed'* || "$REPORT" != *'error=none'* ]]; then
  fail report required_marker_missing none 6
fi
if [[ "$REPORT" == *'preflight_after=denied launch=preflight_denied_abort'* ]]; then
  printf '%s\n' 'RESULT proof=presentation_window_does_not_authorize_activity_start'
elif [[ "$REPORT" == *'preflight_after=allowed launch=secondary_lifecycle_verified'* ]]; then
  [[ "$REPORT" == *'primary_focus_before=yes primary_focus_after=yes'* ]] || fail report primary_focus_not_preserved none 7
  DISPLAY_ID="$(sed -n 's/.* display_id=\(-\?[0-9]*\) presentation_shown=.*/\1/p' <<< "$REPORT")"
  SECONDARY_ID="$(sed -n 's/.* secondary_display=\(-\?[0-9]*\) secondary_task=.*/\1/p' <<< "$REPORT")"
  [[ -n "$DISPLAY_ID" && "$SECONDARY_ID" == "$DISPLAY_ID" ]] || fail report secondary_display_mismatch none 9
  printf '%s\n' 'RESULT proof=own_activity_lifecycle_on_secondary_verified'
else
  fail report gate_or_lifecycle_mismatch none 8
fi
