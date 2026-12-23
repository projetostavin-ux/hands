package org.projetostavin.vdprobe;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.app.Instrumentation;
import android.app.Presentation;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.ImageReader;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Display;
import android.view.View;
import android.view.WindowManager;
import android.widget.TextView;
import java.util.IdentityHashMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

/** API 31 fail-closed diagnostic. It launches only its own synthetic Activity, after preflight. */
public final class ProbeInstrumentation extends Instrumentation {
    private static final long WAIT_MS = 5000L, POLL_MS = 50L;

    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        super.onStart();
        Bundle result = new Bundle();
        result.putString("probe", runProbe());
        finish(Activity.RESULT_OK, result);
    }

    private String runProbe() {
        final Context context = getTargetContext();
        final ActivityManager am = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
        final DisplayManager dm = (DisplayManager) context.getSystemService(Context.DISPLAY_SERVICE);
        final Intent own = new Intent(context, ProbeActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra("role", "secondary");
        ImageReader reader = null;
        VirtualDisplay vd = null;
        GatePresentation presentation = null;
        int displayId = -1;
        String created = "no", privateDisplay = "no", presentationShown = "no";
        String preflightBefore = "not_run", preflightAfter = "not_run";
        String launch = "not_attempted", secondaryDisplay = "-1", error = "none";
        Snap sentinel = Snap.empty(), secondary = Snap.empty();
        String primaryFocusBefore = "unknown", primaryFocusAfter = "unknown";
        try {
            preflightBefore = preflight(am, context, own, Display.DEFAULT_DISPLAY);
            if (!"allowed".equals(preflightBefore)) {
                error = "primary_preflight_denied";
                return report(created, privateDisplay, displayId, presentationShown,
                        preflightBefore, preflightAfter, launch, sentinel, secondary,
                        primaryFocusBefore, primaryFocusAfter, error);
            }
            // The only Activity launched before the gate is this app's synthetic primary sentinel.
            Intent primary = new Intent(context, ProbeActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra("role", "sentinel");
            startActivitySync(primary);
            sentinel = await("sentinel", WAIT_MS);
            primaryFocusBefore = sentinel.focus;

            reader = ImageReader.newInstance(320, 240, PixelFormat.RGBA_8888, 3);
            vd = dm.createVirtualDisplay("presentation-activity-gate", 320, 240, 160,
                    reader.getSurface(), DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY
                | DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION);
            if (vd == null) {
                error = "display_create_null";
                return report(created, privateDisplay, displayId, presentationShown,
                        preflightBefore, preflightAfter, launch, sentinel, secondary,
                        primaryFocusBefore, primaryFocusAfter, error);
            }
            created = "yes";
            Display display = vd.getDisplay();
            displayId = display == null ? -1 : display.getDisplayId();
            privateDisplay = display != null && (display.getFlags() & Display.FLAG_PRIVATE) != 0 ? "yes" : "no";
            if (displayId <= Display.DEFAULT_DISPLAY || !"yes".equals(privateDisplay)) {
                error = "not_private_secondary";
                return report(created, privateDisplay, displayId, presentationShown,
                        preflightBefore, preflightAfter, launch, sentinel, secondary,
                        primaryFocusBefore, primaryFocusAfter, error);
            }

            final Display targetDisplay = display;
            final GatePresentation[] holder = new GatePresentation[1];
            runOnMainSync(new Runnable() {
                @Override public void run() {
                    holder[0] = new GatePresentation(context, targetDisplay);
                    holder[0].show();
                }
            });
            presentation = holder[0];
            presentationShown = awaitPresentation(presentation) ? "yes" : "no";
            if (!"yes".equals(presentationShown)) {
                error = "presentation_not_visible";
                return report(created, privateDisplay, displayId, presentationShown,
                        preflightBefore, preflightAfter, launch, sentinel, secondary,
                        primaryFocusBefore, primaryFocusAfter, error);
            }

            // Recheck this one explicit own synthetic Activity. Never try a launch on denial.
            preflightAfter = preflight(am, context, own, displayId);
            if (!"allowed".equals(preflightAfter)) {
                launch = "preflight_denied_abort";
            } else {
                try {
                    ActivityOptions options = ActivityOptions.makeBasic();
                    options.setLaunchDisplayId(displayId);
                    context.startActivity(own, options.toBundle());
                    launch = "start_returned";
                    secondary = await("secondary", WAIT_MS);
                    secondaryDisplay = Integer.toString(secondary.display);
                    launch = secondary.observed && secondary.display == displayId
                            ? "secondary_lifecycle_verified" : "lifecycle_or_display_mismatch";
                } catch (SecurityException denied) {
                    launch = "security_denied";
                    error = "permission_denied";
                } catch (RuntimeException rejected) {
                    launch = "runtime_rejected";
                    error = "runtime_rejected";
                }
            }
            sentinel = await("sentinel", 1000L);
            secondary = await("secondary", 1000L);
            primaryFocusAfter = sentinel.focus;
        } catch (SecurityException denied) {
            error = "permission_denied";
        } catch (RuntimeException rejected) {
            error = "runtime_rejected";
        } finally {
            if (presentation != null) {
                final GatePresentation p = presentation;
                try { runOnMainSync(p::dismiss); }
                catch (RuntimeException ignored) { if ("none".equals(error)) error = "presentation_dismiss_failed"; }
            }
            if (vd != null) try { vd.release(); }
            catch (RuntimeException ignored) { if ("none".equals(error)) error = "display_release_failed"; }
            if (reader != null) try { reader.close(); }
            catch (RuntimeException ignored) { if ("none".equals(error)) error = "reader_close_failed"; }
        }
        if ("-1".equals(secondaryDisplay)) secondaryDisplay = Integer.toString(secondary.display);
        return report(created, privateDisplay, displayId, presentationShown,
                preflightBefore, preflightAfter, launch, sentinel, secondary,
                primaryFocusBefore, primaryFocusAfter, error);
    }

    private static boolean awaitPresentation(Presentation p) {
        long end = SystemClock.uptimeMillis() + WAIT_MS;
        AtomicBoolean visible = new AtomicBoolean(false);
        do {
            try {
                p.getWindow().getDecorView().post(() -> visible.set(p.isShowing()
                        && p.getWindow().getDecorView().isAttachedToWindow()
                        && p.getWindow().getDecorView().getVisibility() == View.VISIBLE));
                SystemClock.sleep(POLL_MS);
            } catch (RuntimeException ignored) { return false; }
            if (visible.get()) return true;
        } while (SystemClock.uptimeMillis() < end);
        return false;
    }

    private static String preflight(ActivityManager am, Context c, Intent own, int id) {
        try { return am.isActivityStartAllowedOnDisplay(c, id, own) ? "allowed" : "denied"; }
        catch (RuntimeException ignored) { return "error"; }
    }
    private static Snap await(String role, long ms) {
        long end = SystemClock.uptimeMillis() + ms;
        Snap s;
        do { s = Telemetry.latest(role); if (s.observed) return s; SystemClock.sleep(POLL_MS); }
        while (SystemClock.uptimeMillis() < end);
        return Telemetry.latest(role);
    }
    private static String report(String created, String priv, int id, String shown,
            String before, String after, String launch, Snap primary, Snap secondary,
            String focusBefore, String focusAfter, String error) {
        return "created=" + created + " private=" + priv + " display_id=" + id
                + " presentation_shown=" + shown + " preflight_before=" + before
                + " preflight_after=" + after + " launch=" + launch
                + " primary_events=" + primary.events + " primary_focus_before=" + focusBefore
                + " primary_focus_after=" + focusAfter + " secondary_events=" + secondary.events
                + " secondary_display=" + secondary.display + " secondary_task=" + secondary.task
                + " error=" + error + " scope=synthetic_own_activity_no_input_no_privileged_api";
    }
}

/** Genuine application window on the app-owned virtual display; not an Activity/task. */
final class GatePresentation extends Presentation {
    GatePresentation(Context context, Display display) { super(context, display); }
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        TextView marker = new TextView(getContext());
        marker.setText("HANDS SYNTHETIC PRESENTATION");
        marker.setTextSize(20f);
        marker.setTextColor(Color.WHITE);
        marker.setBackgroundColor(Color.rgb(42, 94, 72));
        marker.setGravity(android.view.Gravity.CENTER);
        marker.setLayoutParams(new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT));
        setContentView(marker);
    }
}

final class ProbeActivity extends Activity {
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        String role = getIntent().getStringExtra("role");
        if (role == null) role = "unknown";
        getWindow().getDecorView().setBackgroundColor(Color.rgb(30, 50, 90));
        Telemetry.event(this, role, "created");
    }
    @Override protected void onStart() { super.onStart(); Telemetry.event(this, role(), "started"); }
    @Override protected void onResume() { super.onResume(); Telemetry.event(this, role(), "resumed"); }
    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        Telemetry.focus(this, role(), hasFocus);
    }
    @Override protected void onPause() { Telemetry.event(this, role(), "paused"); super.onPause(); }
    @Override protected void onDestroy() { Telemetry.event(this, role(), "destroyed"); super.onDestroy(); }
    private String role() { String r = getIntent().getStringExtra("role"); return r == null ? "unknown" : r; }
}

final class Telemetry {
    private static final Map<Activity, Rec> RECORDS = new IdentityHashMap<>();
    private static int nextId;
    static synchronized void event(Activity a, String role, String event) {
        Rec r = record(a, role); Display d = a.getDisplay();
        if (d != null) r.display = d.getDisplayId();
        r.task = a.getTaskId();
        if (!r.events.contains(event)) r.events.add(event);
    }
    static synchronized void focus(Activity a, String role, boolean hasFocus) {
        Rec r = record(a, role); r.focus = hasFocus ? "yes" : "no";
        Display d = a.getDisplay(); if (d != null) r.display = d.getDisplayId();
        r.task = a.getTaskId();
    }
    private static Rec record(Activity a, String role) {
        Rec r = RECORDS.get(a);
        if (r == null) { r = new Rec(role, ++nextId); RECORDS.put(a, r); }
        return r;
    }
    static synchronized Snap latest(String role) {
        Rec best = null;
        for (Rec r : RECORDS.values()) if (role.equals(r.role) && (best == null || r.id > best.id)) best = r;
        return best == null ? Snap.empty() : new Snap(best);
    }
}
final class Rec {
    final String role; final int id; final StringBuilder events = new StringBuilder();
    int display = -1, task = -1; String focus = "unknown";
    Rec(String role, int id) { this.role = role; this.id = id; }
}
final class Snap {
    final boolean observed; final int display, task; final String events, focus;
    Snap(Rec r) { observed = r.events.indexOf("created") >= 0; display = r.display;
        task = r.task; events = r.events.length() == 0 ? "none" : r.events.toString(); focus = r.focus; }
    private Snap() { observed = false; display = -1; task = -1; events = "none"; focus = "unknown"; }
    static Snap empty() { return new Snap(); }
}
