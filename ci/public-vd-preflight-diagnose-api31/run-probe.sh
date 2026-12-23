#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"; BUILD="${RUNNER_TEMP:-/tmp}/public-vd-preflight-api31"; SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"; PKG=org.projetostavin.publicvddiag
[[ -n "$SDK" && -s "$SDK/platforms/android-31/android.jar" ]] || { echo "RESULT diagnostic=not_run sdk_api31=missing"; exit 2; }
JAR="$SDK/platforms/android-31/android.jar"; BT="$(printf "%s\n" "$SDK"/build-tools/* | sort -V | tail -n1)"; mkdir -p "$BUILD/classes" "$BUILD/dex"
"$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$JAR" -F "$BUILD/unsigned.apk"
javac -source 8 -target 8 -bootclasspath "$JAR" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/SentinelActivity.java" "$ROOT/TargetActivity.java"
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .
"$BT/d8" --lib "$JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar"
(cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null)
keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" -storepass android -keypass android -alias diag -dname CN=Synthetic-VD-diagnostic -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk"
adb install -t "$BUILD/probe.apk" >/dev/null; adb logcat -c
OUT="$(timeout 120s adb shell am instrument -w "$PKG/.ProbeInstrumentation")"; printf "%s\n" "$OUT"
DIAG="$(adb logcat -d -s System.out:I | grep "VD_DIAG case=" || true)"
printf "%s\n" "$DIAG"
while IFS= read -r line; do
  safe=""
  for token in $line; do
    case "$token" in case=public_own|case=public_own_presentation|created=yes|created=no|preflight=allowed|preflight=denied|preflight=not_run|launched=yes|launched=no|target_display=match|target_display=mismatch|target_display=missing|target_display=skipped_preflight_denied|error=none|error=create_failed|error=not_public|error=security_exception|error=runtime_exception) safe="$safe $token";; esac
  done
  [[ -n "$safe" ]] && echo "::notice title=Sanitized virtual-display preflight::${safe# }"
done <<< "$DIAG"
printf "%s\n" "$OUT" | grep -q "diagnostic=.*cases=2" || { echo "RESULT diagnostic=failed missing_two_case_summary"; exit 3; }
echo "RESULT diagnostic=complete; sanitized annotations emitted above"
