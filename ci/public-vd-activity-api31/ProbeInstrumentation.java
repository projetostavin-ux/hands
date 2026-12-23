package org.projetostavin.publicvdprobe;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.ImageReader;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Display;
import android.view.Surface;

/** Synthetic-only API 31 probe. No permissions, mirroring, device data or input injection. */
public final class ProbeInstrumentation extends Instrumentation {
    private static final long WAIT_MS = 5000;
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        super.onStart();
        String result = runProbe();
        Bundle b = new Bundle();
        b.putString("probe", result);
        System.out.println("PUBLIC_VD_PROBE " + result);
        finish(Activity.RESULT_OK, b);
    }

    private String runProbe() {
        DisplayManager dm = (DisplayManager) getTargetContext().getSystemService(Context.DISPLAY_SERVICE);
        ImageReader reader = null;
        VirtualDisplay vd = null;
        SentinelActivity sentinel = null;
        String created = "no", publicFlag = "no", ownOnly = "no", preflight = "not_run";
        String launched = "no", targetDisplay = "not_run", sentinelFocus = "no", exception = "none";
        int displayId = -1;
        try {
            TargetActivity.reset();
            Intent primaryIntent = new Intent(getTargetContext(), SentinelActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
            sentinel = (SentinelActivity) startActivitySync(primaryIntent);
            waitForFocus(sentinel);
            if (!sentinel.hasWindowFocus()) { exception = "sentinel_not_focused"; return report(created, publicFlag, ownOnly, preflight, launched, targetDisplay, sentinelFocus, exception); }

            reader = ImageReader.newInstance(320, 240, PixelFormat.RGBA_8888, 2);
            Surface surface = reader.getSurface();
            final int flags = DisplayManager.VIRTUAL_DISPLAY_FLAG_PUBLIC
                    | DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY
                    | DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION;
            vd = dm.createVirtualDisplay("synthetic-public-own-content", 320, 240, 160, surface, flags);
            if (vd == null || vd.getDisplay() == null) { exception = "create_failed"; return report(created, publicFlag, ownOnly, preflight, launched, targetDisplay, sentinelFocus, exception); }
            created = "yes";
            Display display = vd.getDisplay();
            displayId = display.getDisplayId();
            publicFlag = ((display.getFlags() & Display.FLAG_PRIVATE) == 0) ? "yes" : "no";
            ownOnly = "yes"; // Exact creation flags above; Android exposes no logical own-only bit.
            if (displayId <= Display.DEFAULT_DISPLAY || !"yes".equals(publicFlag)) {
                exception = "display_flags_mismatch";
                return report(created, publicFlag, ownOnly, preflight, launched, targetDisplay, sentinelFocus, exception);
            }

            Intent target = new Intent(getTargetContext(), TargetActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
            ActivityManager am = (ActivityManager) getTargetContext().getSystemService(Context.ACTIVITY_SERVICE);
            boolean allowed = am.isActivityStartAllowedOnDisplay(sentinel, displayId, target);
            preflight = allowed ? "allowed" : "denied";
            if (!allowed) return report(created, publicFlag, ownOnly, preflight, launched, targetDisplay, sentinelFocus, exception);

            SentinelActivity.focusLossCount = 0;
            final Bundle opts = ActivityOptions.makeBasic().setLaunchDisplayId(displayId).toBundle();
            final SentinelActivity source = sentinel;
            source.runOnUiThread(new Runnable() {
                @Override public void run() { source.startActivity(target, opts); }
            });
            long deadline = SystemClock.uptimeMillis() + WAIT_MS;
            while (SystemClock.uptimeMillis() < deadline && !TargetActivity.resumed) SystemClock.sleep(50);
            if (TargetActivity.resumed) {
                SystemClock.sleep(750); // let display/focus callbacks settle before sampling the sentinel
                launched = TargetActivity.resumed ? "yes" : "no";
                targetDisplay = TargetActivity.observedDisplayId == displayId ? "match" : "mismatch";
            } else {
                targetDisplay = "missing";
            }
            sentinelFocus = sentinel.hasWindowFocus() && SentinelActivity.focusLossCount == 0 ? "yes" : "no";
        } catch (SecurityException denied) {
            exception = "security_denied";
        } catch (RuntimeException failure) {
            exception = "runtime_failure";
        } finally {
            if (TargetActivity.current != null) {
                try { TargetActivity.current.finish(); } catch (RuntimeException ignored) { }
            }
            if (vd != null) { try { vd.release(); } catch (RuntimeException ignored) { } }
            if (reader != null) { try { reader.close(); } catch (RuntimeException ignored) { } }
            if (sentinel != null) { try { sentinel.finish(); } catch (RuntimeException ignored) { } }
        }
        return report(created, publicFlag, ownOnly, preflight, launched, targetDisplay, sentinelFocus, exception);
    }

    private static void waitForFocus(Activity a) {
        long deadline = SystemClock.uptimeMillis() + WAIT_MS;
        while (SystemClock.uptimeMillis() < deadline && !a.hasWindowFocus()) SystemClock.sleep(50);
    }
    private static String report(String c, String p, String o, String pre, String l, String td, String f, String e) {
        return "created=" + c + " public=" + p + " own_only=" + o + " preflight=" + pre
                + " launched=" + l + " target_display=" + td + " sentinel_focus=" + f + " exception=" + e;
    }
}