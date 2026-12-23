# API 31 public/own-content virtual-display Activity probe

This is an emulator-only synthetic proof for a route materially different from `Presentation`: the app creates a *public* virtual display, but explicitly sets `OWN_CONTENT_ONLY` so it does not mirror the default display, then asks the system to launch one of its own opted-in test Activities there.

## Android 12 source/documentation findings

- `DisplayManager` in the Android 12 source defines PUBLIC as non-private; PUBLIC + OWN_CONTENT_ONLY does not auto-mirror. AUTO_MIRROR requires privileged `CAPTURE_VIDEO_OUTPUT`/`CAPTURE_SECURE_VIDEO_OUTPUT` or an appropriate user-consented `MediaProjection`. This probe requests only `PUBLIC | OWN_CONTENT_ONLY | PRESENTATION`, with no projection or capture permission: [AOSP Android 12 DisplayManager.java](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android12-release/core/java/android/hardware/display/DisplayManager.java).
- Android 12 launch policy treats public displays as launchable, but first blocks activities on *untrusted* displays unless the target has `FLAG_ALLOW_EMBEDDED`; the test target opts in via the documented `android:allowEmbedded="true"` manifest attribute. The probe uses only its own explicit target component: [AOSP Android 12 ActivityTaskSupervisor.java](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android12-release/services/core/java/com/android/server/wm/ActivityTaskSupervisor.java), [Activity manifest element](https://developer.android.com/guide/topics/manifest/activity-element#allowembedded).
- API 29+ `ActivityManager.isActivityStartAllowedOnDisplay` is a documented preflight. The code returns without launching on a false result: [ActivityManager API](https://developer.android.com/reference/android/app/ActivityManager#isActivityStartAllowedOnDisplay(android.content.Context,int,android.content.Intent)). ActivityOptions targets the chosen display: [ActivityOptions API](https://developer.android.com/reference/android/app/ActivityOptions#setLaunchDisplayId(int)).

## Important safety boundary

A PUBLIC display is **not private or a security boundary**. Its public semantics allow other apps to open windows/launch onto it; the own-content flag only prevents display mirroring while it has no own windows. Never use this model for confidential or personal content, or claim isolation from other apps. This test contains only fixed synthetic labels, has no app-data/network permissions, injects no input, and measures that the primary sentinel retains window focus without a focus-loss callback while the target Activity is resumed on the requested display. It is not a device/G60 test.

Run `bash ci/public-vd-activity-api31/run-probe.sh` only with a disposable API 31 emulator and Android SDK. It fails closed if SDK/preflight/launch/display/focus assertions fail. The hosted workflow is branch-scoped and runs only on the synthetic test branch or via manual dispatch.
