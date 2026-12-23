#!/usr/bin/env bash
set -Eeuo pipefail
mkdir -p "$RUNNER_TEMP/hands-smoke"
phase=preflight
trap 'rc=$?; echo "::error title=API31 smoke failed::phase=${phase}, line=${LINENO}, exit=${rc}"; adb logcat -d -v brief 2>/dev/null | grep -E "FATAL EXCEPTION|AndroidRuntime|app.hermes.hands|Hands" | tail -n 100 > "$RUNNER_TEMP/hands-smoke/relevant-logcat.txt" || true; exit "$rc"' ERR
echo "::notice title=API31 smoke phase::${phase}"
APK="$GITHUB_WORKSPACE/hands-app/build/outputs/apk/debug/hands-app-debug.apk"
test -s "$APK"
test "$(adb shell getprop ro.build.version.sdk | tr -d '\r')" = 31
phase=disable-network
echo "::notice title=API31 smoke phase::${phase}"
adb shell settings put global airplane_mode_on 1
adb shell am broadcast -a android.intent.action.AIRPLANE_MODE --ez state true >/dev/null
adb shell svc wifi disable >/dev/null 2>&1 || true
adb shell svc data disable >/dev/null 2>&1 || true
adb logcat -c
phase=install
echo "::notice title=API31 smoke phase::${phase}"
adb install -r "$APK" | tee "$RUNNER_TEMP/hands-smoke/install.log"
phase=launch
echo "::notice title=API31 smoke phase::${phase}"
adb shell am start -W -n app.hermes.hands/.MainActivity | tee "$RUNNER_TEMP/hands-smoke/activity.log"
sleep 5
phase=verify-process-and-activity
echo "::notice title=API31 smoke phase::${phase}"
adb shell pidof app.hermes.hands > "$RUNNER_TEMP/hands-smoke/pid.log"
adb shell dumpsys activity activities | grep -E "mResumedActivity|topResumedActivity|app.hermes.hands/.MainActivity" | head -n 12 > "$RUNNER_TEMP/hands-smoke/activity-state.log" || true
adb logcat -d -v brief | grep -E "FATAL EXCEPTION|AndroidRuntime|app.hermes.hands|Hands" | tail -n 120 > "$RUNNER_TEMP/hands-smoke/relevant-logcat.txt" || true
if grep -E "FATAL EXCEPTION|Process: app.hermes.hands.*(died|crash)" "$RUNNER_TEMP/hands-smoke/relevant-logcat.txt"; then echo "::error title=Hands smoke crash::Sanitized crash marker captured."; exit 1; fi
test -s "$RUNNER_TEMP/hands-smoke/pid.log" || { echo "::error title=Hands process missing::App did not remain running; see sanitized evidence artifact."; exit 1; }
echo "Hands PID: $(tr -d '\r' < "$RUNNER_TEMP/hands-smoke/pid.log")" >> "$GITHUB_STEP_SUMMARY"
cat "$RUNNER_TEMP/hands-smoke/activity-state.log" >> "$GITHUB_STEP_SUMMARY"
echo "API 31 app process observed after launch attempt; networking disabled after emulator boot; passive startup only." >> "$GITHUB_STEP_SUMMARY"
