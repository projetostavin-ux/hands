#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$RUNNER_TEMP/vd-probe-build"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
PACKAGE="org.projetostavin.vdprobe"
phase=environment
trap 'rc=$?; echo "::error title=Probe phase::stage=$phase code=$rc"' ERR
mkdir -p "$BUILD/classes" "$BUILD/dex"

if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then
  echo 'RESULT probe=not_run sdk_api31=missing'
  exit 2
fi
ANDROID_JAR="$SDK/platforms/android-31/android.jar"
BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print | sort -V | tail -n 1)"
for tool in aapt d8 apksigner; do
  [[ -x "$BT/$tool" ]] || { echo 'RESULT probe=not_run build_tools=missing'; exit 2; }
done

"$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 \
  -M "$ROOT/AndroidManifest.xml" -I "$ANDROID_JAR" -F "$BUILD/unsigned.apk"
phase=javac
if ! javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR" \
  -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/ProbeActivity.java" 2>"$BUILD/javac.log"; then
  DIAG="$(sed -n 's/^[[:space:]]*\(.*error:.*\)$/\1/p' "$BUILD/javac.log" | head -n 1 | tr -cd '[:alnum:] _.,():<>-')"
  echo "::error title=Probe compile::$DIAG"
  exit 3
fi
phase=jar_d8
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .
"$BT/d8" --lib "$ANDROID_JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1
phase=apk_signing
(cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null)
keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" \
  -storepass android -keypass android -alias isolated-probe \
  -dname 'CN=Isolated Presentation Activity Gate Probe' -keyalg RSA -keysize 2048 -validity 2 \
  >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android \
  --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >/dev/null 2>&1
adb install -t "$BUILD/probe.apk" >/dev/null 2>&1

phase=instrumentation
adb logcat -b crash -c >/dev/null 2>&1 || true
set +e
OUT="$(timeout 120s adb shell am instrument -w "$PACKAGE/.ProbeInstrumentation" 2>"$BUILD/instrumentation.stderr")"
RC=$?
set -e
REPORT="$(printf '%s\n' "$OUT" | sed -n 's/^INSTRUMENTATION_RESULT: probe=//p' | head -n 1)"
FACTS="$(printf '%s\n' "$OUT" | sed -n 's/^INSTRUMENTATION_RESULT: runtime_facts=//p' | head -n 1)"
if [[ -z "$REPORT" ]]; then
 CHECKPOINT="$(printf '%s\n' "$OUT" | sed -nE 's/^INSTRUMENTATION_STATUS: checkpoint=(entered_probe|primary_preflight|before_primary_start|after_primary_start|before_virtual_display|display_verified_private|presentation_show_returned|secondary_preflight|before_secondary_start)$/\1/p' | tail -n 1)"
 CHECKPOINT="${CHECKPOINT:-none_observed}"
 echo "::notice title=Last synthetic checkpoint::$CHECKPOINT"
 SIGNALS="$OUT$(cat "$BUILD/instrumentation.stderr" 2>/dev/null || true)"
 if [[ "$RC" -eq 124 ]]; then DIAG=timeout
 elif grep -Eiq 'FATAL EXCEPTION: main|Exception in (onCreate|onStart)|AndroidRuntime.*FATAL EXCEPTION' <<< "$SIGNALS"; then DIAG=main_thread_exception
 elif grep -Eiq 'ClassNotFoundException|NoClassDefFoundError|Unable to find class|Class .* not found' <<< "$SIGNALS"; then DIAG=class_not_found
 elif grep -Eiq 'INSTRUMENTATION_FAILED:|Unable to find instrumentation|Instrumentation run failed|INSTRUMENTATION_ABORTED' <<< "$SIGNALS"; then DIAG=instrumentation_failure
 elif grep -Eiq 'Permission Denial|SecurityException' <<< "$SIGNALS"; then DIAG=permission_denial
 elif grep -Eiq 'FATAL EXCEPTION|Process .* has died|Process crashed' <<< "$SIGNALS"; then DIAG=process_crash
 elif [[ -z "$SIGNALS" ]]; then DIAG=no_output
 else DIAG=unclassified_failure; fi
 # Only fixed labels are exposed from this disposable emulator crash buffer.
 CRASH="$(timeout 10s adb logcat -b crash -d 2>/dev/null || true)"
 CRASH_KIND=other_or_unavailable
 if grep -Fq 'android.view.WindowManager$InvalidDisplayException' <<< "$CRASH"; then CRASH_KIND=invalid_display
 elif grep -Fq 'java.lang.NoClassDefFoundError' <<< "$CRASH"; then CRASH_KIND=missing_class
 elif grep -Fq 'java.lang.SecurityException' <<< "$CRASH"; then CRASH_KIND=security_exception
 elif grep -Fq 'java.lang.IllegalStateException' <<< "$CRASH"; then CRASH_KIND=illegal_state
 fi
 echo "::notice title=Sanitized crash classification::$CRASH_KIND"
 echo "::error title=Probe diagnostic::$DIAG rc=$RC"
 echo "RESULT instrumentation_diag=$DIAG rc=$RC"
 exit 4
fi

FACTS_REGEX='^feature_secondary=(yes|no|unknown) permission_activity_embedding=(granted|denied|unknown) manifest_allow_embedded=(yes|no|unknown) process_uid_matches_app=(yes|no|unknown) display_flags=(-1|[0-9]+)$'
if [[ ! "$FACTS" =~ $FACTS_REGEX ]]; then
  echo 'RESULT probe=failed_closed malformed_runtime_facts'
  exit 5
fi
printf 'RESULT %s\n' "$FACTS"

REGEX='^created=(yes|no) private=(yes|no) display_id=-?[0-9]+ presentation_shown=(yes|no) preflight_before=(allowed|denied|error|not_run) preflight_after=(allowed|denied|error|not_run) launch=(not_attempted|preflight_denied_abort|start_returned|secondary_lifecycle_verified|lifecycle_or_display_mismatch|security_denied|runtime_rejected) primary_events=[[:alnum:]_,+.-]+ primary_focus_before=(yes|no|unknown) primary_focus_after=(yes|no|unknown) secondary_events=[[:alnum:]_,+.-]+ secondary_display=-?[0-9]+ secondary_task=-?[0-9]+ error=[a-z_]+ scope=synthetic_own_activity_no_input_no_privileged_api$'
if [[ ! "$REPORT" =~ $REGEX ]]; then
  echo 'RESULT probe=failed_closed malformed_instrumentation_report'
  exit 5
fi
printf 'RESULT %s\n' "$REPORT"
echo "::notice title=Validated synthetic probe report::$REPORT"
printf 'RESULT instrumentation_exit=%s\n' "$RC"
printf '%s\n' "$REPORT" "$FACTS" > "$GITHUB_STEP_SUMMARY"
echo 'Runtime facts use public package, permission, process and display APIs; correlate preflight_before/after above.' >> "$GITHUB_STEP_SUMMARY"
echo 'Read the report above for the actual synthetic API 31 result.' >> "$GITHUB_STEP_SUMMARY"
echo 'A Presentation is a window, not an ActivityRecord. No other app, privileged API, root, injected input, or real device is involved.' >> "$GITHUB_STEP_SUMMARY"
if [[ "$RC" -ne 0 || "$REPORT" != *'created=yes'* || "$REPORT" != *'private=yes'* || \
      "$REPORT" != *'presentation_shown=yes'* || "$REPORT" != *'preflight_before=allowed'* || \
      "$REPORT" != *'error=none'* ]]; then
  echo 'RESULT probe=failed_closed required_marker_missing'
  exit 6
fi
if [[ "$REPORT" == *'preflight_after=denied launch=preflight_denied_abort'* ]]; then
  echo 'RESULT proof=presentation_window_does_not_authorize_activity_start'
elif [[ "$REPORT" == *'preflight_after=allowed launch=secondary_lifecycle_verified'* ]]; then
  echo 'RESULT proof=own_activity_lifecycle_on_secondary_verified'
  [[ "$REPORT" == *'primary_focus_before=yes primary_focus_after=yes'* ]] || {
    echo 'RESULT probe=failed_closed primary_focus_not_preserved'; exit 7;
  }
  DISPLAY_ID="$(sed -n 's/.* display_id=\(-\?[0-9]*\) presentation_shown=.*/\1/p' <<< "$REPORT")"
  SECONDARY_ID="$(sed -n 's/.* secondary_display=\(-\?[0-9]*\) secondary_task=.*/\1/p' <<< "$REPORT")"
  [[ -n "$DISPLAY_ID" && "$SECONDARY_ID" == "$DISPLAY_ID" ]] || {
    echo 'RESULT probe=failed_closed secondary_display_mismatch'; exit 9;
  }
else
  echo 'RESULT probe=failed_closed gate_or_lifecycle_mismatch'
  exit 8
fi
