#!/usr/bin/env bash
# Fail closed: only one attached device, and it must be an API 31 emulator.
set -euo pipefail

if [[ -z "${ANDROID_SERIAL:-}" || ! "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]]; then
  echo "Set ANDROID_SERIAL to the intended emulator serial (emulator-NNNN)." >&2
  exit 2
fi
command -v adb >/dev/null || { echo "adb not found on PATH" >&2; exit 2; }

mapfile -t listed < <(adb devices | awk 'NR > 1 && NF >= 2 { print $1 }')
if [[ "${#listed[@]}" -ne 1 || "${listed[0]}" != "$ANDROID_SERIAL" ]]; then
  echo "Refusing to run: expected exactly the selected emulator and no other listed devices." >&2
  printf 'Listed device serials: %s\n' "${listed[*]:-(none)}" >&2
  exit 3
fi
state="$(adb -s "$ANDROID_SERIAL" get-state 2>/dev/null || true)"
api="$(adb -s "$ANDROID_SERIAL" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r')"
qemu="$(adb -s "$ANDROID_SERIAL" shell getprop ro.kernel.qemu 2>/dev/null | tr -d '\r')"
if [[ "$state" != "device" || "$api" != "31" || "$qemu" != "1" ]]; then
  echo "Refusing target: expected an online Android 12 (API 31) emulator; got state=$state api=$api qemu=$qemu." >&2
  exit 4
fi

export ANDROID_SERIAL
exec ./gradlew --no-daemon --max-workers=2 :app:connectedDebugAndroidTest "$@"
