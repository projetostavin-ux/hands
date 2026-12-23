#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"; BUILD="$RUNNER_TEMP/vd-probe-build"; SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"; PACKAGE=org.projetostavin.vdprobe
mkdir -p "$BUILD/classes" "$BUILD/dex"
if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then echo "RESULT probe=not_run sdk_api31=missing"; exit 2; fi
ANDROID_JAR="$SDK/platforms/android-31/android.jar"; BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print | sort -V | tail -n 1)"
for tool in aapt d8 apksigner; do [[ -x "$BT/$tool" ]] || { echo "RESULT probe=not_run build_tools=missing"; exit 2; }; done
"$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$ANDROID_JAR" -F "$BUILD/unsigned.apk"
if ! javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" >/dev/null 2>&1; then echo "::error title=Probe compile::javac_failed"; exit 2; fi
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .; "$BT/d8" --lib "$ANDROID_JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1
(cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null)
keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" -storepass android -keypass android -alias probe -dname "CN=API31 synthetic probe" -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >/dev/null 2>&1
adb install -t "$BUILD/probe.apk" >/dev/null 2>&1
set +e; OUTPUT="$(timeout 120s adb shell am instrument -w "$PACKAGE/.ProbeInstrumentation" 2>/dev/null)"; runner=$?; set -e
REPORT="$(printf '%s\n' "$OUTPUT" | sed -n 's/^INSTRUMENTATION_RESULT: probe=//p' | head -n 1)"
EXPECTED='^created=(yes|no) private=(yes|no) virtual_display_id=-?[0-9]+ sentinel_callback=[a-z_+]+ sentinel_display_id=-?[0-9]+ sentinel_task_id=-?[0-9]+ sentinel_instance_id=-?[0-9]+ launch_preflight=(allowed|denied|not_run) secondary_result=(not_attempted|start_returned|callback_observed|callback_timeout|preflight_denied|security_denied|runtime_rejected) secondary_callback=[a-z_+]+ secondary_display_id=-?[0-9]+ secondary_task_id=-?[0-9]+ secondary_instance_id=-?[0-9]+ display_id_match=(yes|no) same_uid=yes trusted_flag=no special_permissions=none input=none error=(none|[a-z_]+)$'
if [[ -z "$REPORT" || ! "$REPORT" =~ $EXPECTED ]]; then echo "RESULT probe=unavailable sanitized_report=missing_or_invalid"; exit 3; fi
printf "RESULT %s\n" "$REPORT"
for token in $REPORT; do key="${token%%=*}"; value="${token#*=}"; case "$key" in created|private|virtual_display_id|sentinel_callback|sentinel_display_id|sentinel_task_id|sentinel_instance_id|launch_preflight|secondary_result|secondary_callback|secondary_display_id|secondary_task_id|secondary_instance_id|display_id_match|same_uid|trusted_flag|special_permissions|input|error) echo "::notice title=API31 probe metric::$key=$value";; *) echo "::error title=Probe metric::not_whitelisted"; exit 4;; esac; done
{ echo "## Sanitized API 31 same-UID Activity probe"; echo; echo "$REPORT"; echo; echo "No privileged permissions, trusted flags, or input injection. Missing events are not interpreted as causal evidence."; } >> "$GITHUB_STEP_SUMMARY"
if [[ "$runner" -ne 0 ]]; then echo "RESULT instrumentation=failed"; exit 5; fi
if [[ "$REPORT" == *"secondary_result=preflight_denied"* || "$REPORT" == *"secondary_result=security_denied"* ]]; then echo "RESULT activity_launch=android_denied_no_bypass"; exit 0; fi
if [[ "$REPORT" != *"sentinel_callback=created"* && "$REPORT" != *"sentinel_callback=created+"* ]]; then echo "RESULT sentinel=callback_not_observed"; exit 5; fi
if [[ "$REPORT" != *"secondary_result=callback_observed"* || "$REPORT" != *"display_id_match=yes"* ]]; then echo "RESULT secondary=callback_or_display_match_missing"; exit 5; fi
echo "RESULT activity_launch=callback_and_display_id_confirmed"
