#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"; BUILD="$RUNNER_TEMP/focus-input-probe-build"; SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"; PKG=org.projetostavin.vdprobe; phase=environment
if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then echo "RESULT probe=not_run sdk_api31_missing"; exit 2; fi
JAR="$SDK/platforms/android-31/android.jar"; BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print | sort -V | tail -n 1)"; for t in aapt d8 apksigner; do test -x "$BT/$t" || { echo "RESULT probe=not_run missing_tool=$t"; exit 2; }; done
mkdir -p "$BUILD/classes" "$BUILD/dex"; phase=package; "$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$JAR" -F "$BUILD/unsigned.apk"
phase=javac; javac -source 8 -target 8 -bootclasspath "$JAR" -d "$BUILD/classes" "$ROOT/IsolationInstrumentation.java" "$ROOT/FocusSentinelActivity.java"
phase=dex; jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .; "$BT/d8" --lib "$JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1; (cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null)
phase=sign; keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" -storepass android -keypass android -alias synthetic-probe -dname "CN=Synthetic focus input probe" -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1; "$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >/dev/null 2>&1
phase=install; adb install -t "$BUILD/probe.apk" >/dev/null 2>&1; phase=instrumentation; set +e; OUT="$(timeout 90s adb shell am instrument -w "$PKG/.IsolationInstrumentation" 2>&1)"; RC=$?; set -e
REPORT="$(printf "%s\n" "$OUT" | sed -n "s/^INSTRUMENTATION_RESULT: probe=//p" | head -n 1)"; if [[ -z "$REPORT" ]]; then
  if [[ "$RC" -eq 124 || "$RC" -eq 137 ]]; then REASON=instrumentation_timeout
  elif grep -qi "no devices/emulators found" <<<"$OUT"; then REASON=adb_no_device
  elif grep -qi "device offline" <<<"$OUT"; then REASON=adb_device_offline
  elif grep -qi "SecurityException" <<<"$OUT"; then REASON=instrumentation_security_exception
  elif grep -Eqi "ClassNotFoundException|NoClassDefFoundError" <<<"$OUT"; then REASON=instrumentation_class_not_found
  elif grep -Eqi "Unable to find instrumentation|instrumentation info.*not found|class .* not found" <<<"$OUT"; then REASON=instrumentation_component_not_found
  elif grep -Eqi "FATAL EXCEPTION|Process crashed|INSTRUMENTATION_ABORTED" <<<"$OUT"; then REASON=instrumentation_process_crash
  elif grep -Eqi "Permission Denial|permission denied|not allowed" <<<"$OUT"; then REASON=instrumentation_permission_denied
  elif grep -qi "INSTRUMENTATION_STATUS_CODE: -1" <<<"$OUT"; then REASON=instrumentation_reported_failure
  elif grep -qi "INSTRUMENTATION_FAILED" <<<"$OUT"; then REASON=instrumentation_start_failed
  elif [[ -z "$OUT" ]]; then REASON=no_instrumentation_output
  else REASON=result_line_missing
  fi
  printf "RESULT probe=unavailable instrumentation_exit=%s stage=%s reason=%s\n" "$RC" "$phase" "$REASON"
  printf "Probe unavailable: instrumentation_exit=%s stage=%s reason=%s\n" "$RC" "$phase" "$REASON" > "$GITHUB_STEP_SUMMARY"
  echo "::error title=Sanitized probe diagnosis::probe unavailable; exit=$RC; stage=$phase; reason=$REASON"
  exit 3
fi
# Publish only exact, whitelisted RESULT fields. Never forward raw instrumentation output.
SAFE_REPORT=""
read -r -a RESULT_FIELDS <<< "$REPORT"
for token in "${RESULT_FIELDS[@]}"; do
  case "$token" in
    display_create=created|display_create=returned_null|display_create=denied_security_exception|display_create=failed_runtime_exception|display_create=setup_denied_security_exception|display_create=setup_failed_runtime_exception|display_create=not_attempted|id_valid=yes|id_valid=no|display_private=yes|display_private=no|focus_before=yes|focus_before=no|resumed_before=yes|resumed_before=no|focus_after=yes|focus_after=no|resumed_after=yes|resumed_after=no|launch=not_attempted|input=not_injected|cross_display_isolation=not_tested)
      SAFE_REPORT+="${SAFE_REPORT:+ }$token" ;;
    *) ;;
  esac
done
if [[ -z "$SAFE_REPORT" ]]; then
  echo "RESULT probe=unavailable reason=no_whitelisted_fields"
  echo "::warning title=Sanitized probe metrics::No whitelisted RESULT fields were available."
  echo "Probe unavailable: no whitelisted RESULT fields." > "$GITHUB_STEP_SUMMARY"
  exit 5
fi
printf "RESULT %s\n" "$SAFE_REPORT"
echo "::notice title=Sanitized probe metrics::$SAFE_REPORT"
printf "%s\n" "$SAFE_REPORT" > "$GITHUB_STEP_SUMMARY"
echo "Synthetic API 31 only. The probe creates one owned private virtual display and observes one primary-display sentinel instance. It does not launch activities on the virtual display and injects no input. Creation denial/failure is reported without retry or bypass. Focus observations describe only the sentinel in this run; no claim of cross-display input isolation, device isolation, or Hands behavior." >> "$GITHUB_STEP_SUMMARY"
if [[ "$RC" -ne 0 ]]; then echo "RESULT probe=instrumentation_nonzero exit=$RC"; exit 5; fi
