package org.projetostavin.vdprobe;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Display;

/** Inert API probe: creates virtual displays only; never launches or moves a task. */
public final class ProbeInstrumentation extends Instrumentation {
    // API 31 hidden SDK constant value; passed to the public API as a bit only.
    private static final int FLAG_DESTROY_CONTENT_ON_REMOVAL = 1 << 8;

    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    @Override
    public void onStart() {
        super.onStart();
        String report = runProbe();
        Bundle result = new Bundle();
        result.putString("probe", report);
        finish(Activity.RESULT_OK, result);
    }

    private String runProbe() {
        DisplayManager manager = (DisplayManager) getContext().getSystemService(Context.DISPLAY_SERVICE);
        boolean created = false;
        boolean secondaryId = false;
        boolean privateDisplayFlag = false;
        boolean nullSurface = false;
        boolean released = false;
        boolean removed = false;
        int displayId = -1;
        VirtualDisplay display = null;
        int flags = DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY
                | FLAG_DESTROY_CONTENT_ON_REMOVAL;

        try {
            display = manager.createVirtualDisplay("inert-vd-probe", 320, 240, 160, null, flags);
            if (display != null) {
                created = true;
                Display d = display.getDisplay();
                if (d != null) {
                    displayId = d.getDisplayId();
                    secondaryId = displayId > Display.DEFAULT_DISPLAY;
                    int observed = d.getFlags();
                    privateDisplayFlag = (observed & Display.FLAG_PRIVATE) != 0;
                }
                nullSurface = display.getSurface() == null;
            }
        } catch (SecurityException denied) {
            // Emit only fixed outcome indicators; never include exception text.
        } catch (RuntimeException rejected) {
            // Emit only fixed outcome indicators; never include exception text.
        } finally {
            if (display != null) {
                try {
                    display.release();
                    released = true;
                } catch (RuntimeException ignored) {
                    // No raw exception or platform log is included in the report.
                }
            }
        }

        if (released && displayId > Display.DEFAULT_DISPLAY) {
            long deadline = SystemClock.uptimeMillis() + 5000L;
            do {
                if (manager.getDisplay(displayId) == null) {
                    removed = true;
                    break;
                }
                SystemClock.sleep(50L);
            } while (SystemClock.uptimeMillis() < deadline);
        }

        // API 31 VIRTUAL_DISPLAY_FLAG_TRUSTED (0x40), intentionally specified as
        // a literal so this public-SDK-only probe does not depend on hidden APIs.
        String trusted = "not_created";
        VirtualDisplay trustedDisplay = null;
        try {
            trustedDisplay = manager.createVirtualDisplay("inert-vd-probe-trusted", 320, 240, 160,
                    null, flags | 0x40);
            if (trustedDisplay == null) {
                trusted = "returned_null";
            } else {
                trusted = "created";
            }
        } catch (SecurityException denied) {
            trusted = "security_denied";
        } catch (RuntimeException rejected) {
            trusted = "other_rejected";
        } finally {
            if (trustedDisplay != null) {
                try {
                    trustedDisplay.release();
                } catch (RuntimeException ignored) {
                    // No task or activity has been created by this probe.
                }
            }
        }

        return "untrusted_created=" + yes(created)
                + " secondary_id_valid=" + yes(secondaryId)
                + " private_display_flag=" + yes(privateDisplayFlag)
                + " own_content_requested=yes"
                + " destroy_on_removal_requested=yes"
                + " surface_null=" + yes(nullSurface)
                + " released=" + yes(released)
                + " removed=" + yes(removed)
                + " trusted=" + trusted;
    }

    private static String yes(boolean value) {
        return value ? "yes" : "no";
    }
}
