package org.projetostavin.vdprobe;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.ImageReader;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Display;

/** API 31 synthetic observation only: create a private display, no launch or input injection. */
public final class IsolationInstrumentation extends Instrumentation {
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }

    @Override public void onStart() {
        super.onStart();
        Bundle result = new Bundle();
        result.putString("probe", probe());
        finish(Activity.RESULT_OK, result);
    }

    private String probe() {
        String create = "not_attempted";
        boolean focusBefore = false, focusAfter = false, resumedBefore = false, resumedAfter = false;
        boolean idValid = false, isPrivate = false;
        ImageReader reader = null;
        VirtualDisplay vd = null;
        FocusSentinelActivity sentinel = null;
        try {
            sentinel = (FocusSentinelActivity) startActivitySync(
                    new android.content.Intent(getTargetContext(), FocusSentinelActivity.class)
                            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK));
            waitForIdleSync();
            SystemClock.sleep(250);
            focusBefore = sentinel.isWindowFocused();
            resumedBefore = sentinel.isResumedForProbe();
            reader = ImageReader.newInstance(160, 120, PixelFormat.RGBA_8888, 2);
            try {
                DisplayManager dm = (DisplayManager) getTargetContext().getSystemService(Context.DISPLAY_SERVICE);
                vd = dm.createVirtualDisplay("synthetic-untrusted-focus-observation", 160, 120, 120,
                        reader.getSurface(), DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
                if (vd == null) {
                    create = "returned_null";
                } else {
                    create = "created";
                    Display display = vd.getDisplay();
                    if (display != null) {
                        idValid = display.getDisplayId() != Display.DEFAULT_DISPLAY;
                        isPrivate = (display.getFlags() & Display.FLAG_PRIVATE) != 0;
                    }
                }
            } catch (SecurityException denied) {
                create = "denied_security_exception";
            } catch (RuntimeException failed) {
                create = "failed_runtime_exception";
            }
            waitForIdleSync();
            SystemClock.sleep(250);
            focusAfter = sentinel.isWindowFocused();
            resumedAfter = sentinel.isResumedForProbe();
        } catch (SecurityException denied) {
            if ("not_attempted".equals(create)) create = "setup_denied_security_exception";
        } catch (RuntimeException failed) {
            if ("not_attempted".equals(create)) create = "setup_failed_runtime_exception";
        } finally {
            if (vd != null) try { vd.release(); } catch (RuntimeException ignored) { }
            if (reader != null) try { reader.close(); } catch (RuntimeException ignored) { }
        }
        return "display_create=" + create + " id_valid=" + yes(idValid) + " display_private=" + yes(isPrivate)
                + " focus_before=" + yes(focusBefore) + " resumed_before=" + yes(resumedBefore)
                + " focus_after=" + yes(focusAfter) + " resumed_after=" + yes(resumedAfter)
                + " launch=not_attempted input=not_injected cross_display_isolation=not_tested";
    }

    private static String yes(boolean value) { return value ? "yes" : "no"; }
}
