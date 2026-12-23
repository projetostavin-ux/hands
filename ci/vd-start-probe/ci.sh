#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"; TMP="${RUNNER_TEMP:-/tmp}"; SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}}"
PKG=org.projetostavin.vdstart; BUILD="$TMP/vd-start-build"; LOG="$TMP/vd-start-private.log"; EMULATOR_PID=""; CURRENT_STAGE=setup
report() {
  local row="$1"
  if [[ ! "$row" =~ ^stage=[a-z_]+\ outcome=(ok|failed|completed)\ reason=[a-z0-9_]+$ ]]; then row='stage=report outcome=failed reason=invalid_internal_result'; fi
  printf 'RESULT %s\n' "$row"
  printf '::notice title=Sanitized API31 probe::%s\n' "$row"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '### Sanitized CI result\n\n`%s`\n\n' "$row" >> "$GITHUB_STEP_SUMMARY"; fi
}
fail() { report "stage=$1 outcome=failed reason=$2"; exit 1; }
on_error() { trap - ERR; fail "${CURRENT_STAGE:-setup}" unexpected_error; }
cleanup() {
  if [[ -n "$EMULATOR_PID" ]]; then "$SDK/platform-tools/adb" -s emulator-5554 emu kill >/dev/null 2>&1 || true; wait "$EMULATOR_PID" 2>/dev/null || true; fi
  rm -rf "$BUILD"; rm -f "$LOG"
}
trap on_error ERR
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
CURRENT_STAGE=kvm
[[ -c /dev/kvm ]] || fail kvm device_missing
if ! sudo chmod a+rw /dev/kvm >"$LOG" 2>&1; then fail kvm permission_denied; fi
[[ -r /dev/kvm && -w /dev/kvm ]] || fail kvm access_not_verified
report 'stage=kvm outcome=ok reason=runner_accessible'
CURRENT_STAGE=sdk_setup
mkdir -p "$BUILD/classes" "$BUILD/dex"
SM="$(command -v sdkmanager || true)"; if [[ -z "$SM" ]]; then for f in "$SDK"/cmdline-tools/*/bin/sdkmanager; do [[ -x "$f" ]] && SM="$f"; done; fi
[[ -n "$SM" ]] || fail setup sdkmanager_unavailable
SDKBIN="$(dirname "$SM")"; AVD="$SDKBIN/avdmanager"; if [[ ! -x "$AVD" ]]; then for f in "$SDK"/cmdline-tools/*/bin/avdmanager; do [[ -x "$f" ]] && AVD="$f" && SDKBIN="$(dirname "$f")"; done; fi
[[ -x "$AVD" ]] || fail setup avdmanager_unavailable
# diagnostic-only: report sanitized license pipeline codes, then always stop here.
# Keep errexit unchanged around the pipeline; ERR must be disabled until PIPESTATUS
# has been copied immediately, otherwise the producer status can be lost.
trap - ERR
set +e
yes 2>/dev/null | "$SM" --sdk_root="$SDK" --licenses >"$LOG" 2>&1
LIC_PIPESTATUS=("${PIPESTATUS[@]}")
set -e
trap on_error ERR
if [[ "${#LIC_PIPESTATUS[@]}" -ne 2 ]]; then fail setup license_status_invalid; fi
LIC_PRODUCER="${LIC_PIPESTATUS[0]}"
LIC_CONSUMER="${LIC_PIPESTATUS[1]}"
for _license_rc in "$LIC_PRODUCER" "$LIC_CONSUMER"; do
  [[ "$_license_rc" =~ ^(0|[1-9][0-9]{0,2})$ ]] || fail setup license_status_invalid
  (( 10#$_license_rc <= 255 )) || fail setup license_status_invalid
done
LICENSE_CODES="license_producer_rc=$LIC_PRODUCER license_consumer_rc=$LIC_CONSUMER"
printf '::notice title=SDK license diagnostic::%s\n' "$LICENSE_CODES"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '%s\n' "$LICENSE_CODES" >> "$GITHUB_STEP_SUMMARY"; fi
# Preserve the original acceptance checks; never continue beyond this diagnostic.
if [[ "$LIC_CONSUMER" != 0 || ( "$LIC_PRODUCER" != 0 && "$LIC_PRODUCER" != 141 ) ]]; then exit 1; fi
exit 0
if ! "$SM" --sdk_root="$SDK" 'platforms;android-31' 'build-tools;35.0.0' 'platform-tools' 'emulator' 'system-images;android-31;google_apis;x86_64' >"$LOG" 2>&1; then fail setup sdk_install_failed; fi
export PATH="$SDK/platform-tools:$SDK/emulator:$SDKBIN:$PATH"; ADB="$SDK/platform-tools/adb"; BT="$SDK/build-tools/35.0.0"; JAR="$SDK/platforms/android-31/android.jar"
[[ -x "$ADB" && -s "$JAR" && -x "$BT/aapt" && -x "$BT/d8" && -x "$BT/apksigner" && -s "$BT/core-lambda-stubs.jar" ]] || fail setup inputs_missing
if ! printf 'no\n' | "$AVD" create avd --force --name vd-start-api31 --package 'system-images;android-31;google_apis;x86_64' >"$LOG" 2>&1; then fail setup avd_creation_failed; fi
CURRENT_STAGE=emulator
"$SDK/emulator/emulator" -avd vd-start-api31 -port 5554 -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -no-snapshot -no-metrics >"$LOG" 2>&1 & EMULATOR_PID=$!
READY=no; for _ in $(seq 1 120); do S="$("$ADB" -s emulator-5554 get-state 2>/dev/null || true)"; if [[ "$S" == device ]]; then READY=yes; break; fi; sleep 2; done
[[ "$READY" == yes ]] || fail emulator boot_timeout
DEVICES="$("$ADB" devices 2>/dev/null | awk 'NR>1 && NF {print $1 " " $2}')"; [[ "$DEVICES" == 'emulator-5554 device' ]] || fail emulator unexpected_adb_devices
BOOT=no; for _ in $(seq 1 120); do BOOT="$("$ADB" -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null || true)"; BOOT="${BOOT//$'\r'/}"; [[ "$BOOT" == 1 ]] && break; sleep 2; done
[[ "$BOOT" == 1 ]] || fail emulator boot_incomplete
API="$("$ADB" -s emulator-5554 shell getprop ro.build.version.sdk 2>/dev/null || true)"; API="${API//$'\r'/}"; [[ "$API" == 31 ]] || fail emulator api31_mismatch
report 'stage=emulator outcome=ok reason=android12_api31_booted'
CURRENT_STAGE=package
if ! "$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$JAR" -F "$BUILD/unsigned.apk" >"$LOG" 2>&1; then fail package apk_build_failed; fi
CURRENT_STAGE=compile
if ! javac -source 8 -target 8 -bootclasspath "$JAR:$BT/core-lambda-stubs.jar" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/ProbeActivity.java" >"$BUILD/javac.log" 2>&1; then fail compile javac_failed; fi
CURRENT_STAGE=package
if ! jar cf "$BUILD/classes.jar" -C "$BUILD/classes" . >"$LOG" 2>&1 || ! "$BT/d8" --lib "$JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >"$LOG" 2>&1 || ! (cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex) >"$LOG" 2>&1; then fail package dex_packaging_failed; fi
CURRENT_STAGE=sign
if ! keytool -genkeypair -noprompt -keystore "$BUILD/key" -storepass android -keypass android -alias vd-start -dname 'CN=VD Start Probe' -keyalg RSA -keysize 2048 -validity 2 >"$LOG" 2>&1 || ! "$BT/apksigner" sign --ks "$BUILD/key" --ks-pass pass:android --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >"$LOG" 2>&1; then fail sign apk_sign_failed; fi
CURRENT_STAGE=install
if ! "$ADB" -s emulator-5554 install -t "$BUILD/probe.apk" >"$LOG" 2>&1; then fail install apk_install_failed; fi
report 'stage=install outcome=ok reason=apk_installed_on_emulator_5554'
CURRENT_STAGE=instrumentation
set +e; timeout 90s "$ADB" -s emulator-5554 shell am instrument -w "$PKG/.ProbeInstrumentation" >"$BUILD/instrumentation.out" 2>&1; RC=$?; set -e
[[ "$RC" == 0 ]] || fail instrumentation instrument_failed
if ! SAFE="$(python3 - "$BUILD/instrumentation.out" <<'PY'
from pathlib import Path
import re,sys
s=Path(sys.argv[1]).read_text(errors='replace')
v=[x.split('INSTRUMENTATION_RESULT: probe=',1)[1] for x in s.splitlines() if x.startswith('INSTRUMENTATION_RESULT: probe=')]
p=re.compile(r'^api=([0-9]{1,3}) outcome=(api_mismatch|display_create_failed|display_not_private|preflight_error|preflight_denied|launch_security_denied|launch_runtime_rejected|activity_not_observed|activity_opened|activity_display_mismatch|runtime_error) display_id=(-1|[0-9]+) private=(yes|no) preflight=(not_run|allowed|denied|error) launch=(not_attempted|start_returned|security_denied|runtime_rejected) opened=(yes|no) requested=(-1|[0-9]+) actual=(-1|[0-9]+) match=(unknown|yes|no)$')
if len(v)!=1: sys.exit(1)
m=p.fullmatch(v[0])
if not m: sys.exit(1)
a,o,d,pv,pre,la,op,req,act,ma=m.groups()
if a!='31' or (pre=='denied' and la!='not_attempted') or (pre in ('not_run','error') and la!='not_attempted'): sys.exit(1)
if ma=='yes' and not (op=='yes' and la=='start_returned' and pre=='allowed' and req==act==d and pv=='yes'): sys.exit(1)
if o=='preflight_denied' and not (pre=='denied' and la=='not_attempted' and op=='no'): sys.exit(1)
print(v[0])
PY
)"; then fail instrumentation sanitized_report_invalid; fi
report 'stage=probe outcome=completed reason=validated_api31_decision'
printf 'PROBE %s\n' "$SAFE"
printf '::notice title=Sanitized API31 probe facts::%s\n' "$SAFE"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '### Sanitized probe facts\n\n`%s`\n\n' "$SAFE" >> "$GITHUB_STEP_SUMMARY"; fi
