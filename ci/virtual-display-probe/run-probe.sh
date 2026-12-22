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
set +e
JAVAC_OUTPUT="$(javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR" \
  -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" 2>&1)"
JAVAC_STATUS=$?
set -e
if [[ "$JAVAC_STATUS" -ne 0 ]]; then
  if [[ "$JAVAC_OUTPUT" == *"cannot find symbol"* ]]; then JAVAC_DIAG=cannot_find_symbol
  elif [[ "$JAVAC_OUTPUT" == *"package "*" does not exist"* ]]; then JAVAC_DIAG=missing_package
  elif [[ "$JAVAC_OUTPUT" == *"incompatible types"* ]]; then JAVAC_DIAG=type_mismatch
  elif [[ "$JAVAC_OUTPUT" == *"not public"* || "$JAVAC_OUTPUT" == *"has private access"* ]]; then JAVAC_DIAG=inaccessible_api
  elif [[ "$JAVAC_OUTPUT" == *"';' expected"* || "$JAVAC_OUTPUT" == *"illegal start"* || "$JAVAC_OUTPUT" == *"reached end"* ]]; then JAVAC_DIAG=syntax_error
  else JAVAC_DIAG=unclassified_compile_error; fi
  JAVAC_DETAIL="$(printf '%s\n' "$JAVAC_OUTPUT" | sed -n 's/^[[:space:]].*error:[[:space:]]*//p' | head -n 1 | tr -cd '[:alnum:] _.,():<>-')"
  JAVAC_DETAIL="${JAVAC_DETAIL:0:180}"
  echo "::error title=Javac diagnostic::$JAVAC_DIAG; $JAVAC_DETAIL"
  exit "$JAVAC_STATUS"
fi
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

if [[ ! "$REPORT" =~ ^created=(yes|no)[[:space:]]id_valid=(yes|no)[[:space:]]private=(yes|no)[[:space:]]initial=(on|off|other|missing|not_run)[[:space:]]cycles=[0-3][[:space:]]id_same=(yes|no)[[:space:]]invalid_surface=(invalid|still_valid|not_run)[[:space:]]invalid_set=(rejected|accepted|unsupported|not_run)[[:space:]]recovered=(on|off|other|missing|not_run)[[:space:]]released=(yes|no)[[:space:]]removed=(yes|no)[[:space:]]primary_same=(yes|no)[[:space:]]exception=(none|[a-z_]+)$ ]]; then
  echo 'RESULT probe=unavailable instrumentation_report=invalid'
  exit 4
fi
printf 'RESULT %s\n' "$REPORT"
printf 'RESULT instrumentation_exit=%s\n' "$INSTRUMENTATION_EXIT"
printf 'RESULT scope=synthetic_image_reader_no_permissions_no_shizuku_no_activity_no_tasks_no_apps\n'
printf 'RESULT claim_limit=display_surface_lifecycle_only_not_app_retention_or_isolation\n'
printf '%s\n' "$REPORT" > "$GITHUB_STEP_SUMMARY"
echo 'API 31 synthetic-only check: three bounded surface detach/reattach cycles, then a closed ImageReader surface validity and setSurface rejection check, restore, and display removal. No permissions, Shizuku, pixels, inputs, Activities, or tasks.' >> "$GITHUB_STEP_SUMMARY"
echo 'This tests display/surface lifecycle behavior only; it does not prove app/task retention, isolation, or Activity behavior.' >> "$GITHUB_STEP_SUMMARY"

if [[ "$INSTRUMENTATION_EXIT" -ne 0 || \
      "$REPORT" != *'created=yes'* || "$REPORT" != *'id_valid=yes'* || \
      "$REPORT" != *'private=yes'* || "$REPORT" != *'initial=on'* || \
      "$REPORT" != *'cycles=3'* || "$REPORT" != *'id_same=yes'* || \
      "$REPORT" != *'invalid_surface=invalid'* || "$REPORT" != *'invalid_set=rejected'* || \
      "$REPORT" != *'recovered=on'* || "$REPORT" != *'released=yes'* || \
      "$REPORT" != *'removed=yes'* || "$REPORT" != *'primary_same=yes'* || \
      "$REPORT" != *'exception=none'* ]]; then
  echo 'RESULT probe=failed_closed required_marker_missing'
  exit 5
fi
