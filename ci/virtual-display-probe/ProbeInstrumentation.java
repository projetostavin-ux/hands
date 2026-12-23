package org.projetostavin.vdprobe;

import android.app.Activity;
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
import android.widget.TextView;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.Map;

/** Same-UID synthetic API 31 probe; never injects input or requests privileges. */
public final class ProbeInstrumentation extends Instrumentation {
    private static final long WAIT_MS = 5000L, SAMPLE_MS = 1000L, POLL_MS = 50L;
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        super.onStart(); Bundle result = new Bundle(); result.putString("probe", runProbe());
        finish(Activity.RESULT_OK, result);
    }
    private String runProbe() {
        DisplayManager dm = (DisplayManager)getContext().getSystemService(Context.DISPLAY_SERVICE);
        ImageReader reader = null; VirtualDisplay vd = null; int displayId = -1;
        String created = "no", priv = "no", launch = "not_attempted", error = "none";
        RecordSnap sentinel = RecordSnap.empty(), secondary = RecordSnap.empty();
        try {
            Intent main = new Intent(getContext(), ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            main.putExtra("role", "sentinel"); startActivitySync(main);
            sentinel = waitFor("sentinel", WAIT_MS, true);
            reader = ImageReader.newInstance(320, 240, PixelFormat.RGBA_8888, 2);
            Surface surface = reader.getSurface();
            vd = dm.createVirtualDisplay("same-uid-private-activity-probe", 320, 240, 160, surface,
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
            if (vd == null) error = "display_create_rejected";
            else {
                created = "yes"; Display d = vd.getDisplay(); displayId = d == null ? -1 : d.getDisplayId();
                priv = d != null && (d.getFlags() & Display.FLAG_PRIVATE) != 0 ? "yes" : "no";
                try {
                    Intent own = new Intent(getContext(), ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    own.putExtra("role", "secondary"); ActivityOptions options = ActivityOptions.makeBasic();
                    options.setLaunchDisplayId(displayId); startActivitySync(own, options.toBundle()); launch = "start_returned";
                } catch (SecurityException denied) { launch = "security_denied"; error = "permission_denied"; }
                  catch (RuntimeException rejected) { launch = "runtime_rejected"; error = "runtime_rejected"; }
                if ("start_returned".equals(launch)) {
                    secondary = waitFor("secondary", WAIT_MS, true);
                    launch = secondary.observed ? "callback_observed" : "callback_timeout";
                }
                sentinel = waitFor("sentinel", SAMPLE_MS, false);
                secondary = waitFor("secondary", SAMPLE_MS, false);
            }
        } catch (SecurityException denied) { error = "permission_denied"; }
          catch (RuntimeException rejected) { error = "runtime_rejected"; }
        finally {
            if (vd != null) try { vd.release(); } catch (RuntimeException ignored) { error = "release_failed"; }
            if (reader != null) try { reader.close(); } catch (RuntimeException ignored) { error = "surface_close_failed"; }
        }
        String match = secondary.observed && secondary.displayId == displayId ? "yes" : "no";
        return "created=" + created + " private=" + priv + " virtual_display_id=" + displayId
          + " sentinel_callback=" + sentinel.events + " sentinel_display_id=" + sentinel.displayId
          + " sentinel_task_id=" + sentinel.taskId + " sentinel_instance_id=" + sentinel.instance
          + " secondary_result=" + launch + " secondary_callback=" + secondary.events
          + " secondary_display_id=" + secondary.displayId + " secondary_task_id=" + secondary.taskId
          + " secondary_instance_id=" + secondary.instance + " display_id_match=" + match
          + " same_uid=yes trusted_flag=no special_permissions=none input=none error=" + error;
    }
    private static RecordSnap waitFor(String role, long timeout, boolean requireCallback) {
        long end = SystemClock.uptimeMillis() + timeout; RecordSnap s;
        do { s = Telemetry.latest(role); if (!requireCallback || s.observed) return s; SystemClock.sleep(POLL_MS); }
        while (SystemClock.uptimeMillis() < end);
        return Telemetry.latest(role);
    }
}

final class ProbeActivity extends Activity {
    private String role = "unknown";
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state); role = getIntent().getStringExtra("role");
        if (!"sentinel".equals(role) && !"secondary".equals(role)) role = "unknown";
        Telemetry.event(this, role, "created"); TextView label = new TextView(this);
        label.setText("SYNTHETIC PROBE / " + role + " / no input injected"); setContentView(label);
    }
    @Override protected void onStart() { super.onStart(); Telemetry.event(this, role, "started"); }
    @Override protected void onResume() { super.onResume(); Telemetry.event(this, role, "resumed"); }
    @Override protected void onPause() { Telemetry.event(this, role, "paused"); super.onPause(); }
    @Override protected void onStop() { Telemetry.event(this, role, "stopped"); super.onStop(); }
    @Override protected void onDestroy() { Telemetry.event(this, role, "destroyed"); super.onDestroy(); }
    @Override public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused); Telemetry.event(this, role, focused ? "focus_gained" : "focus_lost");
    }
}
final class Telemetry {
    private static final Map<Activity, ActivityRecord> INSTANCES = new IdentityHashMap<>();
    private static int next = 1;
    static synchronized void event(Activity a, String role, String event) {
        ActivityRecord r = INSTANCES.get(a);
        if (r == null) { r = new ActivityRecord(role, next++); INSTANCES.put(a, r); }
        Display d = a.getDisplay(); if (d != null) r.display = d.getDisplayId();
        r.task = a.getTaskId(); if (!r.events.contains(event)) r.events.add(event);
    }
    static synchronized RecordSnap latest(String role) {
        ActivityRecord best = null;
        for (ActivityRecord r : INSTANCES.values()) if (role.equals(r.role) && (best == null || r.instance > best.instance)) best = r;
        return best == null ? RecordSnap.empty() : new RecordSnap(best);
    }
}
final class ActivityRecord {
    final String role; final int instance; final ArrayList<String> events = new ArrayList<>();
    int display = -1, task = -1;
    ActivityRecord(String role, int instance) { this.role = role; this.instance = instance; }
}
final class RecordSnap {
    final boolean observed; final int displayId, taskId, instance; final String events;
    RecordSnap(ActivityRecord r) { observed = r.events.contains("created"); displayId = r.display; taskId = r.task;
        instance = r.instance; events = String.join("+", r.events); }
    private RecordSnap() { observed = false; displayId = -1; taskId = -1; instance = -1; events = "none"; }
    static RecordSnap empty() { return new RecordSnap(); }
}
