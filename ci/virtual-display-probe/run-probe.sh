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
  -dname 'CN=Inert Virtual Display Probe' -keyalg RSA -keysize 2048 -validity 2 \
  >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android \
  --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >/dev/null 2>&1

adb install -t "$BUILD/probe.apk" >/dev/null 2>&1
phase=instrumentation
set +e
INSTRUMENTATION_OUTPUT="$(timeout 120s adb shell am instrument -w "$PACKAGE/.ProbeInstrumentation" 2>/dev/null)"
INSTRUMENTATION_EXIT=$?
set -e

# Accept only the single fixed-key report emitted by the inert instrumentation.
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
fi
if [[ ! "$REPORT" =~ ^untrusted_created=(yes|no)[[:space:]]secondary_id_valid=(yes|no)[[:space:]]private_display_flag=(yes|no)[[:space:]]own_content_requested=yes[[:space:]]destroy_on_removal_requested=yes[[:space:]]surface_null=(yes|no)[[:space:]]released=(yes|no)[[:space:]]removed=(yes|no)[[:space:]]trusted=(security_denied|created|returned_null|other_rejected|not_created)$ ]]; then
  echo 'RESULT probe=unavailable instrumentation_report=missing_or_invalid'
  exit 3
fi
printf 'RESULT %s\n' "$REPORT"
echo "::notice title=Virtual display probe::$REPORT"
printf 'RESULT instrumentation_exit=%s\n' "$INSTRUMENTATION_EXIT"
printf 'RESULT scope=instrumentation_only_no_activity_no_tasks_no_user_apps\n'
printf 'RESULT build=runner_aapt_javac_d8_apksigner android_api=31\n'
printf '%s\n' "$REPORT" > "$GITHUB_STEP_SUMMARY"
echo 'The probe uses a synthetic instrumentation package only; it starts no Activity, touches no application tasks, changes no device permissions/settings, and publishes fixed indicators only.' >> "$GITHUB_STEP_SUMMARY"
echo 'OWN_CONTENT_ONLY and DESTROY_CONTENT_ON_REMOVAL are supplied as create flags; the public API exposes only the resulting Display.FLAG_PRIVATE bit, not those input bits individually.' >> "$GITHUB_STEP_SUMMARY"

if [[ "$INSTRUMENTATION_EXIT" -ne 0 || "$REPORT" != *'untrusted_created=yes'* || \
      "$REPORT" != *'secondary_id_valid=yes'* || "$REPORT" != *'private_display_flag=yes'* || \
      "$REPORT" != *'own_content_requested=yes'* || \
      "$REPORT" != *'destroy_on_removal_requested=yes'* || "$REPORT" != *'surface_null=yes'* || \
      "$REPORT" != *'released=yes'* || "$REPORT" != *'removed=yes'* ]]; then
  exit 4
fi
