#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${RUNNER_TEMP:-/tmp}/public-vd-api31"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
PACKAGE=org.projetostavin.publicvdprobe
if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then echo "RESULT probe=not_run sdk_api31=missing"; exit 2; fi
ANDROID_JAR="$SDK/platforms/android-31/android.jar"
BT="$(printf "%s\n" "$SDK"/build-tools/* | sort -V | tail -n1)"
for tool in aapt d8 apksigner; do [[ -x "$BT/$tool" ]] || { echo "RESULT probe=not_run missing=$tool"; exit 2; }; done
mkdir -p "$BUILD/classes" "$BUILD/dex"
"$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$ANDROID_JAR" -F "$BUILD/unsigned.apk"
if javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/SentinelActivity.java" "$ROOT/TargetActivity.java" 2>"$BUILD/javac.stderr"; then
  sed -E "s#${ROOT}/##g; s#${SDK}/#<android-sdk>/#g" "$BUILD/javac.stderr" >&2
else
  sed -E "s#${ROOT}/##g; s#${SDK}/#<android-sdk>/#g" "$BUILD/javac.stderr" >&2
  exit 1
fi
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .
"$BT/d8" --lib "$ANDROID_JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar"
(cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null)
keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" -storepass android -keypass android -alias probe -dname "CN=Synthetic Public VD Probe" -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk"
adb install -t "$BUILD/probe.apk" >/dev/null
OUT="$(timeout 120s adb shell am instrument -w "$PACKAGE/.ProbeInstrumentation")"
REPORT="$(printf "%s\n" "$OUT" | sed -n "s/^INSTRUMENTATION_RESULT: probe=//p" | head -n1)"
[[ "$REPORT" =~ ^created=(yes|no)[[:space:]]public=(yes|no)[[:space:]]own_only=(yes|no)[[:space:]]preflight=(allowed|denied|not_run)[[:space:]]launched=(yes|no)[[:space:]]target_display=(match|mismatch|missing|not_run)[[:space:]]sentinel_focus=(yes|no)[[:space:]]exception=(none|[a-z_]+)$ ]] || { echo "RESULT probe=failed report=missing_or_invalid"; exit 3; }
printf "RESULT %s\n" "$REPORT"
if [[ "$REPORT" != *"created=yes"* || "$REPORT" != *"public=yes"* || "$REPORT" != *"own_only=yes"* || "$REPORT" != *"preflight=allowed"* || "$REPORT" != *"launched=yes"* || "$REPORT" != *"target_display=match"* || "$REPORT" != *"sentinel_focus=yes"* || "$REPORT" != *"exception=none"* ]]; then
  echo "::error file=ci/public-vd-activity-api31/ProbeInstrumentation.java,line=74,title=validated probe report::${REPORT}"
  echo "RESULT probe=failed_closed"
  exit 4
fi