#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"; BUILD="$RUNNER_TEMP/presentation-probe"; SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"; PKG=org.projetostavin.presentationprobe
test -n "$SDK"; JAR="$SDK/platforms/android-31/android.jar"; BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print | sort -V | tail -n1)"; mkdir -p "$BUILD/classes" "$BUILD/dex"
"$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$JAR" -F "$BUILD/app.apk"
javac -source 8 -target 8 -bootclasspath "$JAR" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/SentinelActivity.java"
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .; "$BT/d8" --lib "$JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1; (cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/app.apk" classes.dex >/dev/null)
keytool -genkeypair -noprompt -keystore "$BUILD/test.keystore" -storepass android -keypass android -alias test -dname "CN=Synthetic Presentation Probe" -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1; "$BT/apksigner" sign --ks "$BUILD/test.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/signed.apk" "$BUILD/app.apk" >/dev/null 2>&1; adb install -t "$BUILD/signed.apk" >/dev/null
set +e; OUT="$(timeout 90s adb shell am instrument -w "$PKG/.ProbeInstrumentation" 2>&1)"; RC=$?; set -e; echo "$OUT" | grep "^INSTRUMENTATION_RESULT: probe=" | cut -d= -f2-; test "$RC" -eq 0
