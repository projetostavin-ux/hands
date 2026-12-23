#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"; BUILD="$RUNNER_TEMP/presentation-probe"; SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"; PKG=org.projetostavin.presentationprobe
test -n "$SDK"; JAR="$SDK/platforms/android-31/android.jar"; BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print | sort -V | tail -n1)"; mkdir -p "$BUILD/classes" "$BUILD/dex"
"$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$JAR" -F "$BUILD/app.apk"
javac -source 8 -target 8 -bootclasspath "$JAR" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/SentinelActivity.java"
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .; "$BT/d8" --lib "$JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1; (cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/app.apk" classes.dex >/dev/null)
keytool -genkeypair -noprompt -keystore "$BUILD/test.keystore" -storepass android -keypass android -alias test -dname "CN=Synthetic Presentation Probe" -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1; "$BT/apksigner" sign --ks "$BUILD/test.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/signed.apk" "$BUILD/app.apk" >/dev/null 2>&1; adb install -t "$BUILD/signed.apk" >/dev/null
set +e
OUT="$(timeout 90s adb shell am instrument -w "$PKG/.ProbeInstrumentation" 2>&1)"; RC=$?
set -e
mapfile -t RESULTS < <(printf "%s\n" "$OUT" | sed -n "s/^INSTRUMENTATION_RESULT: probe=//p")
mapfile -t CODES < <(printf "%s\n" "$OUT" | sed -n "s/^INSTRUMENTATION_CODE: //p")
if [[ $RC -ne 0 || ${#RESULTS[@]} -ne 1 || ${#CODES[@]} -ne 1 || "${CODES[0]}" != "-1" ]]; then
 NOTICE="result=instrumentation_error command_rc=$RC result_records=${#RESULTS[@]} code_records=${#CODES[@]}"; echo "::notice title=Presentation probe::$NOTICE"; echo "$NOTICE" >> "$GITHUB_STEP_SUMMARY"; exit 1
fi
METRICS="${RESULTS[0]}"
if [[ ! "$METRICS" =~ ^stage=(none|start|sentinel_start|surface_create|virtual_display_create|display_validate|presentation_construct|view_create|set_content|presentation_show_main_thread|focus_after|done)[[:space:]]error=(none|SecurityException|IllegalStateException|IllegalArgumentException|NullPointerException|RuntimeException|OtherException)[[:space:]]display_create=(created|returned_null|denied_security_exception|failed_runtime_exception)[[:space:]]presentation=(shown|not_showing|denied_security_exception|failed_runtime_exception|not_attempted)[[:space:]]display_id=([0-9]+|none)[[:space:]]focus_before=(yes|no|unknown)[[:space:]]focus_after=(yes|no|unknown)[[:space:]]launch=not_attempted[[:space:]]input=not_injected$ ]]; then
 NOTICE="result=malformed_instrumentation_metrics command_rc=$RC"; echo "::notice title=Presentation probe::$NOTICE"; echo "$NOTICE" >> "$GITHUB_STEP_SUMMARY"; exit 1
fi
STAGE="${BASH_REMATCH[1]}"; ERROR="${BASH_REMATCH[2]}"; CREATE="${BASH_REMATCH[3]}"; SHOWN="${BASH_REMATCH[4]}"; DISPLAY_ID="${BASH_REMATCH[5]}"; BEFORE="${BASH_REMATCH[6]}"; AFTER="${BASH_REMATCH[7]}"
NOTICE="result=measured stage=$STAGE error=$ERROR display_create=$CREATE presentation=$SHOWN display_id=$DISPLAY_ID focus_before=$BEFORE focus_after=$AFTER launch=not_attempted input=not_injected"
echo "::notice title=Presentation probe::$NOTICE"; echo "$NOTICE" >> "$GITHUB_STEP_SUMMARY"
if [[ "$STAGE" != done || "$ERROR" != none || "$CREATE" != created || "$SHOWN" != shown || ! "$DISPLAY_ID" =~ ^[1-9][0-9]*$ || "$BEFORE" != yes || "$AFTER" != yes ]]; then exit 1; fi
