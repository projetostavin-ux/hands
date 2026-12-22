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
  if [[ ! -x "$BT/$tool" ]]; then
    echo 'RESULT probe=not_run build_tools=missing'
    exit 2
  fi
done

"$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 \
  -M "$ROOT/AndroidManifest.xml" -I "$ANDROID_JAR" -F "$BUILD/unsigned.apk"
phase=javac
javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR" \
  -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" 2>/dev/null
phase=jar_d8
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .
"$BT/d8" --lib "$ANDROID_JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1
phase=apk_signing
(
  cd "$BUILD/dex"
  "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null
)
keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" \
  -storepass android -keypass android -alias inert-probe \
  -dname 'CN=Inert Virtual Display Pause Probe' -keyalg RSA -keysize 2048 -validity 2 \
  >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android \
  --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >/dev/null 2>&1

adb install -t "$BUILD/probe.apk" >/dev/null 2>&1
phase=instrumentation
set +e
INSTRUMENTATION_OUTPUT="$(timeout 120s adb shell am instrument -w "$PACKAGE/.ProbeInstrumentation" 2>/dev/null)"
INSTRUMENTATION_EXIT=$?
set -e

# Accept only one fixed-key categorical report. Never print raw emulator output or exception text.
REPORT="$(printf '%s\n' "$INSTRUMENTATION_OUTPUT" | sed -n 's/^INSTRUMENTATION_RESULT: probe=//p' | head -n 1)"
if [[ -z "$REPORT" ]]; then
  if [[ "$INSTRUMENTATION_EXIT" -eq 124 ]]; then
    echo 'RESULT instrumentation_diag=timeout'
  elif [[ "$INSTRUMENTATION_OUTPUT" == *'FATAL EXCEPTION'* ]]; then
    echo 'RESULT instrumentation_diag=process_crash'
  elif [[ "$INSTRUMENTATION_OUTPUT" == *'Permission Denial'* ]]; then
    echo 'RESULT instrumentation_diag=permission_denial'
  elif [[ "$INSTRUMENTATION_OUTPUT" == *'INSTRUMENTATION_FAILED:'* ]]; then
    echo 'RESULT instrumentation_diag=runner_failed'
  elif [[ -z "$INSTRUMENTATION_OUTPUT" ]]; then
    echo 'RESULT instrumentation_diag=no_output'
  else
    echo 'RESULT instrumentation_diag=unclassified_failure'
  fi
  exit 3
fi

if [[ ! "$REPORT" =~ ^created=(yes|no)[[:space:]]display_id_recorded=(yes|no)[[:space:]]private=(yes|no)[[:space:]]initial_present=(yes|no)[[:space:]]initial_state=(on|off|doze|doze_suspend|unknown)[[:space:]]detached=(yes|no)[[:space:]]pause_present=(yes|no)[[:space:]]pause_state=(on|off|doze|doze_suspend|unknown)[[:space:]]reattached=(yes|no)[[:space:]]resumed_present=(yes|no)[[:space:]]resumed_state=(on|off|doze|doze_suspend|unknown)[[:space:]]id_same=(yes|no)[[:space:]]released=(yes|no)[[:space:]]removed=(yes|no)[[:space:]]primary_before=(on|off|doze|doze_suspend|unknown|unavailable)[[:space:]]primary_after=(on|off|doze|doze_suspend|unknown|unavailable)[[:space:]]primary_same=(yes|no|unavailable)[[:space:]]exception=(none|create_returned_null|display_id_invalid|image_reader_security_denied|image_reader_runtime_exception|create_security_denied|create_runtime_exception|initial_poll_security_denied|initial_poll_runtime_exception|detach_security_denied|detach_runtime_exception|pause_poll_security_denied|pause_poll_runtime_exception|reattach_security_denied|reattach_runtime_exception|resume_poll_security_denied|resume_poll_runtime_exception|release_runtime_exception|reader_close_runtime_exception|remove_poll_security_denied|remove_poll_runtime_exception)$ ]]; then
  echo 'RESULT probe=unavailable instrumentation_report=invalid'
  exit 4
fi
printf 'RESULT %s\n' "$REPORT"
printf 'RESULT instrumentation_exit=%s\n' "$INSTRUMENTATION_EXIT"
printf 'RESULT scope=synthetic_image_reader_no_permissions_no_shizuku_no_activity_no_tasks_no_apps\n'
printf 'RESULT claim_limit=display_lifecycle_only_not_task_retention_or_isolation\n'
printf '%s\n' "$REPORT" > "$GITHUB_STEP_SUMMARY"
echo 'Synthetic API 31 check: one private virtual display receives only an inert ImageReader surface. The script records the same display ID and state, detaches the surface, checks bounded OFF/presence, reattaches and checks bounded ON, then releases and checks removal. It requests no permissions, uses no Shizuku, reads no display content, and starts or moves no Activity/task.' >> "$GITHUB_STEP_SUMMARY"
echo 'Primary display comparison uses only DisplayManager display ID 0 presence/state (no pixels or content). This does not establish that app tasks remain on a display or that a display is isolated.' >> "$GITHUB_STEP_SUMMARY"

if [[ "$INSTRUMENTATION_EXIT" -ne 0 || \
      "$REPORT" != *'created=yes'* || "$REPORT" != *'display_id_recorded=yes'* || \
      "$REPORT" != *'private=yes'* || "$REPORT" != *'initial_present=yes'* || \
      "$REPORT" != *'initial_state=on'* || "$REPORT" != *'detached=yes'* || \
      "$REPORT" != *'pause_present=yes'* || "$REPORT" != *'pause_state=off'* || \
      "$REPORT" != *'reattached=yes'* || "$REPORT" != *'resumed_present=yes'* || \
      "$REPORT" != *'resumed_state=on'* || "$REPORT" != *'id_same=yes'* || \
      "$REPORT" != *'released=yes'* || "$REPORT" != *'removed=yes'* || \
      "$REPORT" != *'primary_same=yes'* && "$REPORT" != *'primary_same=unavailable'* || \
      "$REPORT" != *'exception=none'* ]]; then
  exit 5
fi
