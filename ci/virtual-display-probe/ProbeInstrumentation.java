package org.projetostavin.vdprobe;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.hardware.display.DisplayManager;
import android.media.ImageReader;
import android.hardware.display.VirtualDisplay;
import android.os.Bundle;
import android.os.SystemClock;
import android.graphics.PixelFormat;
import android.view.Display;
import android.view.Surface;

/** Synthetic API 31 lifecycle probe. It never creates, launches, or moves an Activity/task. */
public final class ProbeInstrumentation extends Instrumentation {
    private static final long POLL_TIMEOUT_MS = 5000L;
    private static final long POLL_INTERVAL_MS = 50L;

    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    @Override
    public void onStart() {
        super.onStart();
        Bundle result = new Bundle();
        result.putString("probe", runProbe());
        finish(Activity.RESULT_OK, result);
    }

    private String runProbe() {
        DisplayManager manager = (DisplayManager) getContext().getSystemService(Context.DISPLAY_SERVICE);
        ImageReader reader = null;
        VirtualDisplay vd = null;
        int displayId = -1;
        boolean created = false;
        boolean idRecorded = false;
        boolean privateDisplay = false;
        boolean initialPresent = false;
        String initialState = "unknown";
        boolean detached = false;
        boolean pausePresent = false;
        String pauseState = "unknown";
        boolean reattached = false;
        boolean resumedPresent = false;
        String resumedState = "unknown";
        boolean sameId = false;
        boolean released = false;
        boolean removed = false;
        String exception = "none";
        String stage = "image_reader";

        String primaryBefore = readPrimaryState(manager);
        try {
            reader = ImageReader.newInstance(320, 240, PixelFormat.RGBA_8888, 2);
            Surface inertSurface = reader.getSurface();
            stage = "create";
            vd = manager.createVirtualDisplay("inert-vd-pause-probe", 320, 240, 160,
                    inertSurface, DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
            if (vd != null) {
                created = true;
                Display createdDisplay = vd.getDisplay();
                if (createdDisplay != null) {
                    displayId = createdDisplay.getDisplayId();
                    idRecorded = displayId > Display.DEFAULT_DISPLAY;
                    privateDisplay = (createdDisplay.getFlags() & Display.FLAG_PRIVATE) != 0;
                }
                if (!idRecorded) {
                    exception = "display_id_invalid";
                } else {
                    stage = "initial_poll";
                    Observation initial = waitForState(manager, displayId, Display.STATE_ON);
                    initialPresent = initial.present;
                    initialState = stateName(initial.state);
                    if (initial.present && initial.state == Display.STATE_ON) {
                        stage = "detach";
                        vd.setSurface(null);
                        detached = true;
                        stage = "pause_poll";
                        Observation paused = waitForState(manager, displayId, Display.STATE_OFF);
                        pausePresent = paused.present;
                        pauseState = stateName(paused.state);
                        if (pausePresent && paused.state == Display.STATE_OFF) {
                            stage = "reattach";
                            vd.setSurface(inertSurface);
                            reattached = true;
                            Display afterAttach = vd.getDisplay();
                            sameId = afterAttach != null && afterAttach.getDisplayId() == displayId;
                            stage = "resume_poll";
                            Observation resumed = waitForState(manager, displayId, Display.STATE_ON);
                            resumedPresent = resumed.present;
                            resumedState = stateName(resumed.state);
                        }
                    }
                }
            } else {
                exception = "create_returned_null";
            }
        } catch (SecurityException denied) {
            exception = stage + "_security_denied";
        } catch (RuntimeException rejected) {
            exception = stage + "_runtime_exception";
        } finally {
            if (vd != null) {
                try {
                    vd.release();
                    released = true;
                } catch (RuntimeException rejected) {
                    if ("none".equals(exception)) exception = "release_runtime_exception";
                }
            }
            if (reader != null) {
                try {
                    reader.close();
                } catch (RuntimeException ignored) {
                    if ("none".equals(exception)) exception = "reader_close_runtime_exception";
                }
            }
        }

        if (released && idRecorded) {
            try {
                long deadline = SystemClock.uptimeMillis() + POLL_TIMEOUT_MS;
                do {
                    if (manager.getDisplay(displayId) == null) {
                        removed = true;
                        break;
                    }
                    SystemClock.sleep(POLL_INTERVAL_MS);
                } while (SystemClock.uptimeMillis() < deadline);
            } catch (SecurityException denied) {
                if ("none".equals(exception)) exception = "remove_poll_security_denied";
            } catch (RuntimeException rejected) {
                if ("none".equals(exception)) exception = "remove_poll_runtime_exception";
            }
        }

        String primaryAfter = readPrimaryState(manager);
        String primarySame = "unavailable";
        if (!"unavailable".equals(primaryBefore) && !"unavailable".equals(primaryAfter)) {
            primarySame = primaryBefore.equals(primaryAfter) ? "yes" : "no";
        }

        return "created=" + yes(created)
                + " display_id_recorded=" + yes(idRecorded)
                + " private=" + yes(privateDisplay)
                + " initial_present=" + yes(initialPresent)
                + " initial_state=" + initialState
                + " detached=" + yes(detached)
                + " pause_present=" + yes(pausePresent)
                + " pause_state=" + pauseState
                + " reattached=" + yes(reattached)
                + " resumed_present=" + yes(resumedPresent)
                + " resumed_state=" + resumedState
                + " id_same=" + yes(sameId)
                + " released=" + yes(released)
                + " removed=" + yes(removed)
                + " primary_before=" + primaryBefore
                + " primary_after=" + primaryAfter
                + " primary_same=" + primarySame
                + " exception=" + exception;
    }

    private static Observation waitForState(DisplayManager manager, int displayId, int expected) {
        long deadline = SystemClock.uptimeMillis() + POLL_TIMEOUT_MS;
        boolean present = false;
        int state = Display.STATE_UNKNOWN;
        do {
            Display display = manager.getDisplay(displayId);
            if (display == null) {
                present = false;
            } else {
                present = true;
                state = display.getState();
                if (state == expected) return new Observation(true, state);
            }
            SystemClock.sleep(POLL_INTERVAL_MS);
        } while (SystemClock.uptimeMillis() < deadline);
        return new Observation(present, state);
    }

    private static String readPrimaryState(DisplayManager manager) {
        try {
            Display primary = manager.getDisplay(Display.DEFAULT_DISPLAY);
            return primary == null ? "unavailable" : stateName(primary.getState());
        } catch (SecurityException denied) {
            return "unavailable";
        } catch (RuntimeException rejected) {
            return "unavailable";
        }
    }

    private static String stateName(int state) {
        if (state == Display.STATE_ON) return "on";
        if (state == Display.STATE_OFF) return "off";
        if (state == Display.STATE_DOZE) return "doze";
        if (state == Display.STATE_DOZE_SUSPEND) return "doze_suspend";
        return "unknown";
    }

    private static String yes(boolean value) {
        return value ? "yes" : "no";
    }

    private static final class Observation {
        final boolean present;
        final int state;

        Observation(boolean present, int state) {
            this.present = present;
            this.state = state;
        }
    }
}
