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
import android.view.Surface;

/** API 31 synthetic probe. Never starts, creates, or moves any Activity/task. */
// Surface invalidation is reported as observed; the probe accepts either API behavior.
public final class ProbeInstrumentation extends Instrumentation {
    private static final int CYCLES = 3;
    private static final long TIMEOUT_MS = 5000L;
    private static final long INTERVAL_MS = 50L;

    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        super.onStart();
        Bundle result = new Bundle();
        result.putString("probe", runProbe());
        finish(Activity.RESULT_OK, result);
    }

    private String runProbe() {
        DisplayManager dm = (DisplayManager) getContext().getSystemService(Context.DISPLAY_SERVICE);
        ImageReader reader = null;
        VirtualDisplay vd = null;
        int id = -1, cycles = 0;
        boolean created = false, idValid = false, isPrivate = false;
        boolean released = false, removed = false, sameId = true;
        String initial = "not_run", invalid = "not_run", invalidSet = "not_run";
        String recovered = "not_run", exception = "none", stage = "reader";
        String primaryBefore = primary(dm), primaryAfter = "unavailable";
        try {
            reader = ImageReader.newInstance(320, 240, PixelFormat.RGBA_8888, 2);
            Surface validSurface = reader.getSurface();
            stage = "create";
            vd = dm.createVirtualDisplay("inert-vd-cycles", 320, 240, 160, validSurface,
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
            created = vd != null;
            if (vd == null) {
                exception = "create_null";
            } else {
                Display d = vd.getDisplay();
                id = d == null ? -1 : d.getDisplayId();
                idValid = id > Display.DEFAULT_DISPLAY;
                isPrivate = d != null && (d.getFlags() & Display.FLAG_PRIVATE) != 0;
                if (!idValid) exception = "display_id_invalid";
                else {
                    stage = "initial_poll";
                    initial = state(waitFor(dm, id, Display.STATE_ON));
                    for (int i = 0; i < CYCLES && "on".equals(initial); i++) {
                        stage = "detach";
                        vd.setSurface(null);
                        stage = "pause_poll";
                        if (!"off".equals(state(waitFor(dm, id, Display.STATE_OFF)))) break;
                        stage = "reattach";
                        vd.setSurface(validSurface);
                        Display now = vd.getDisplay();
                        sameId &= now != null && now.getDisplayId() == id;
                        stage = "resume_poll";
                        if (!"on".equals(state(waitFor(dm, id, Display.STATE_ON)))) break;
                        cycles++;
                    }
                    // Close a separate reader to obtain a real invalid Surface. No display/task input.
                    stage = "invalid_surface";
                    ImageReader doomed = ImageReader.newInstance(16, 16, PixelFormat.RGBA_8888, 2);
                    Surface stale = doomed.getSurface();
                    doomed.close();
                    invalid = stale.isValid() ? "still_valid" : "invalid";
                    if (!stale.isValid()) {
                        try {
                            vd.setSurface(stale);
                            invalidSet = "accepted";
                        } catch (RuntimeException rejected) {
                            invalidSet = "rejected";
                        }
                    } else {
                        invalidSet = "unsupported";
                    }
                    // Always restore the live synthetic surface; then verify the display recovers.
                    stage = "restore_surface";
                    vd.setSurface(validSurface);
                    recovered = state(waitFor(dm, id, Display.STATE_ON));
                }
            }
        } catch (SecurityException denied) {
            exception = stage + "_denied";
        } catch (RuntimeException rejected) {
            exception = stage + "_rejected";
        } finally {
            if (vd != null) {
                try { vd.release(); released = true; }
                catch (RuntimeException ignored) { if ("none".equals(exception)) exception = "release_failed"; }
            }
            if (reader != null) {
                try { reader.close(); }
                catch (RuntimeException ignored) { if ("none".equals(exception)) exception = "reader_close_failed"; }
            }
        }
        if (released && idValid) {
            try {
                long deadline = SystemClock.uptimeMillis() + TIMEOUT_MS;
                do {
                    if (dm.getDisplay(id) == null) { removed = true; break; }
                    SystemClock.sleep(INTERVAL_MS);
                } while (SystemClock.uptimeMillis() < deadline);
            } catch (RuntimeException ignored) {
                if ("none".equals(exception)) exception = "remove_poll_failed";
            }
        }
        primaryAfter = primary(dm);
        String primarySame = (!"unavailable".equals(primaryBefore) && primaryBefore.equals(primaryAfter)) ? "yes" : "no";
        return "created=" + yes(created) + " id_valid=" + yes(idValid) + " private=" + yes(isPrivate)
                + " initial=" + initial + " cycles=" + cycles + " id_same=" + yes(sameId)
                + " invalid_surface=" + invalid + " invalid_set=" + invalidSet + " recovered=" + recovered
                + " released=" + yes(released) + " removed=" + yes(removed)
                + " primary_same=" + primarySame + " exception=" + exception;
    }

    private static Observation waitFor(DisplayManager dm, int id, int expected) {
        long deadline = SystemClock.uptimeMillis() + TIMEOUT_MS;
        boolean present = false;
        int state = Display.STATE_UNKNOWN;
        do {
            Display d = dm.getDisplay(id);
            present = d != null;
            if (present) {
                state = d.getState();
                if (state == expected) return new Observation(true, state);
            }
            SystemClock.sleep(INTERVAL_MS);
        } while (SystemClock.uptimeMillis() < deadline);
        return new Observation(present, state);
    }
    private static String primary(DisplayManager dm) {
        try {
            Display d = dm.getDisplay(Display.DEFAULT_DISPLAY);
            return d == null ? "unavailable" : state(new Observation(true, d.getState()));
        } catch (RuntimeException denied) { return "unavailable"; }
    }
    private static String state(Observation o) {
        if (!o.present) return "missing";
        if (o.state == Display.STATE_ON) return "on";
        if (o.state == Display.STATE_OFF) return "off";
        return "other";
    }
    private static String yes(boolean b) { return b ? "yes" : "no"; }
    private static final class Observation {
        final boolean present; final int state;
        Observation(boolean present, int state) { this.present = present; this.state = state; }
    }
}
