#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$RUNNER_TEMP/vd-diagnose-build"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
PACKAGE="org.projetostavin.vdprobe"
phase=environment
fail() {
  local category="$1" code="${2:-2}"
  echo "::error title=Probe failure::$phase:$category"
  echo "RESULT runner_diag=$category"
  exit "$code"
}
trap 'rc=$?; echo "::error title=Probe phase::stage=$phase category=unexpected_shell_failure"; echo "RESULT runner_diag=stage_${phase}_unexpected"' ERR
mkdir -p "$BUILD/classes" "$BUILD/dex"
if [[ -z "$SDK" || ! -s "$SDK/platforms/android-31/android.jar" ]]; then fail sdk_api31_missing; fi
ANDROID_JAR="$SDK/platforms/android-31/android.jar"
BT="$(find "$SDK/build-tools" -mindepth 1 -maxdepth 1 -type d -print | sort -V | tail -n 1)"
for tool in aapt d8 apksigner; do [[ -x "$BT/$tool" ]] || fail build_tools_missing; done
phase=manifest
if ! "$BT/aapt" package -f --min-sdk-version 31 --target-sdk-version 31 -M "$ROOT/AndroidManifest.xml" -I "$ANDROID_JAR" -F "$BUILD/unsigned.apk" >/dev/null 2>&1; then fail manifest_invalid; fi
phase=javac
set +e
JOUT="$(javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR" -d "$BUILD/classes" "$ROOT/ProbeInstrumentation.java" "$ROOT/ProbeActivity.java" 2>&1)"
JRC=$?
set -e
if [[ $JRC -ne 0 ]]; then
  if [[ "$JOUT" == *"cannot find symbol"* ]]; then d=cannot_find_symbol; elif [[ "$JOUT" == *"package "*" does not exist"* ]]; then d=missing_package; elif [[ "$JOUT" == *"incompatible types"* ]]; then d=type_mismatch; elif [[ "$JOUT" == *"not public"* || "$JOUT" == *"has private access"* ]]; then d=inaccessible_api; elif [[ "$JOUT" == *"';' expected"* || "$JOUT" == *"illegal start"* ]]; then d=syntax_error; else d=unclassified_compile_error; fi
  echo "::error title=Compile category::$d"; echo "RESULT runner_diag=compile_$d"; exit "$JRC"
fi
phase=dex
jar cf "$BUILD/classes.jar" -C "$BUILD/classes" .
if ! "$BT/d8" --lib "$ANDROID_JAR" --min-api 31 --output "$BUILD/dex" "$BUILD/classes.jar" >/dev/null 2>&1; then echo 'RESULT runner_diag=dex_failed'; exit 2; fi
phase=apk
(cd "$BUILD/dex" && "$BT/aapt" add "$BUILD/unsigned.apk" classes.dex >/dev/null)
keytool -genkeypair -noprompt -keystore "$BUILD/probe.keystore" -storepass android -keypass android -alias probe -dname 'CN=API31 synthetic diagnostic' -keyalg RSA -keysize 2048 -validity 2 >/dev/null 2>&1
"$BT/apksigner" sign --ks "$BUILD/probe.keystore" --ks-pass pass:android --key-pass pass:android --out "$BUILD/probe.apk" "$BUILD/unsigned.apk" >/dev/null 2>&1
phase=install
if ! adb install -t "$BUILD/probe.apk" >/dev/null 2>&1; then echo 'RESULT runner_diag=install_failed'; exit 2; fi
phase=instrumentation
set +e
OUT="$(timeout 120s adb shell am instrument -w "$PACKAGE/.ProbeInstrumentation" 2>/dev/null)"
RC=$?
set -e
REPORT="$(printf '%s\n' "$OUT" | sed -n 's/^INSTRUMENTATION_RESULT: probe=//p' | head -n 1)"
if [[ -z "$REPORT" ]]; then if [[ $RC -eq 124 ]]; then d=timeout; elif [[ "$OUT" == *'FATAL EXCEPTION'* ]]; then d=process_crash; elif [[ "$OUT" == *'Permission Denial'* ]]; then d=permission_denial; elif [[ "$OUT" == *'INSTRUMENTATION_FAILED:'* ]]; then d=runner_failed; elif [[ -z "$OUT" ]]; then d=empty_output; else d=result_absent_other; fi; echo "RESULT instrumentation_diag=$d"; exit 3; fi
EXPECTED='^feature_secondary=(yes|no) uid_process=-?[0-9]+ uid_instrumentation=-?[0-9]+ uid_target=-?[0-9]+ uid_resolved=-?[0-9]+ uid_process_eq_instrumentation=(yes|no) uid_process_eq_target=(yes|no) uid_process_eq_resolved=(yes|no) context_relation=(same_uid|different_uid) resolved_activity=(match|missing|other|error) activity_enabled=(yes|no|unknown) activity_exported=(yes|no|unknown) activity_resizeable=(manifest_true|unknown) activity_flags=-?[0-9]+ preflight0_instrumentation=(allowed|denied|error) preflight0_target=(allowed|denied|error) created=(yes|no) private=(yes|no) virtual_display_id=-?[0-9]+ preflight_vd_instrumentation=(allowed|denied|error|not_run) preflight_vd_target=(allowed|denied|error|not_run) launch_result=(not_attempted|feature_unsupported|preflight_denied|uid_mismatch|display_not_private|start_returned|security_denied|runtime_rejected|callback_observed|callback_timeout) sentinel_callback=[a-z_+]+ sentinel_display_id=-?[0-9]+ sentinel_task_id=-?[0-9]+ secondary_callback=[a-z_+]+ secondary_display_id=-?[0-9]+ secondary_task_id=-?[0-9]+ display_id_match=(yes|no) trusted_flag=no special_permissions=none input=none error=(none|[a-z_]+)$'
if [[ ! "$REPORT" =~ $EXPECTED ]]; then echo 'RESULT instrumentation_diag=report_schema_invalid'; exit 4; fi
printf 'RESULT %s\n' "$REPORT"
# Put the complete decision evidence in one short annotation before per-field notices.
field() {
  printf '%s\n' "$REPORT" | tr ' ' '\n' | awk -F= -v key="$1" '$1 == key { print $2; exit }'
}
callback=no
[[ "$(field secondary_callback)" != none ]] && callback=yes
summary="feature=$(field feature_secondary) same_uid=$(field context_relation) preflight_display0=$(field preflight0_target) preflight_target_display=$(field preflight_vd_target) launch=$(field launch_result) callback=$callback display_private_flag=$(field private)"
echo "::notice title=API31 decision evidence::$summary"
for token in $REPORT; do key="${token%%=*}"; value="${token#*=}"; echo "::notice title=API31 diagnostic::$key=$value"; done
{ echo '## API 31 private virtual-display diagnostics'; echo; echo "$REPORT"; echo; echo 'A denied target-context preflight is never followed by an Activity launch. UIDs are from the disposable emulator only; no permissions, trusted flags, or injected input.'; } >> "$GITHUB_STEP_SUMMARY"
if [[ "$REPORT" == *'launch_result=preflight_denied'* ]]; then echo 'RESULT launch_guard=denied_not_attempted'; else echo 'RESULT launch_guard=preflight_respected'; fi
if [[ $RC -ne 0 ]]; then echo 'RESULT instrumentation_diag=nonzero_exit_with_report'; exit 5; fi
