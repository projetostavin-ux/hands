package org.projetostavin.vdprobe;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.ImageReader;
import android.os.Bundle;
import android.os.Process;
import android.os.SystemClock;
import android.view.Display;
import android.view.Surface;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.Map;

/** Synthetic API 31 diagnostic. It never launches when display preflight denies. */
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
        Context instrumentationContext = getContext();
        Context targetContext = getTargetContext();
        PackageManager pm = targetContext.getPackageManager();
        ActivityManager am = (ActivityManager) targetContext.getSystemService(Context.ACTIVITY_SERVICE);
        DisplayManager dm = (DisplayManager) targetContext.getSystemService(Context.DISPLAY_SERVICE);
        int processUid = Process.myUid();
        int instrumentationUid = instrumentationContext.getApplicationInfo().uid;
        int targetUid = targetContext.getApplicationInfo().uid;
        int resolvedUid = -1;
        boolean secondaryFeature = pm.hasSystemFeature(PackageManager.FEATURE_ACTIVITIES_ON_SECONDARY_DISPLAYS);
        String resolved = "missing", enabled = "unknown", exported = "unknown";
        String resizeable = "unknown", activityFlags = "unavailable";
        Intent own = new Intent(targetContext, ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        own.putExtra("role", "secondary");
        try {
            ResolveInfo ri = pm.resolveActivity(own, PackageManager.MATCH_DEFAULT_ONLY);
            if (ri != null && ri.activityInfo != null) {
                ActivityInfo ai = ri.activityInfo;
                resolved = (targetContext.getPackageName().equals(ai.packageName)
                        && ProbeActivity.class.getName().equals(ai.name)) ? "match" : "other";
                resolvedUid = ai.applicationInfo == null ? -1 : ai.applicationInfo.uid;
                enabled = yes(ai.enabled && (ai.applicationInfo == null || ai.applicationInfo.enabled));
                exported = yes(ai.exported);
                // This isolated APK manifest declares resizeableActivity=true.
                // Android 12 hides the corresponding ActivityInfo resize-mode helpers.
                resizeable = "manifest_true";
                activityFlags = Integer.toString(ai.flags);
            }
        } catch (RuntimeException ignored) { resolved = "error"; }

        String p0Instr = preflight(am, instrumentationContext, own, Display.DEFAULT_DISPLAY);
        String p0Target = preflight(am, targetContext, own, Display.DEFAULT_DISPLAY);
        ImageReader reader = null;
        VirtualDisplay vd = null;
        String created = "no", privateDisplay = "no", pVdInstr = "not_run", pVdTarget = "not_run";
        String launch = "not_attempted", error = "none";
        int displayId = -1;
        Snap sentinel = Snap.empty(), secondary = Snap.empty();
        try {
            if ("allowed".equals(p0Target)) {
                Intent sentinelIntent = new Intent(targetContext, ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                sentinelIntent.putExtra("role", "sentinel");
                startActivitySync(sentinelIntent);
                sentinel = await("sentinel", WAIT_MS);
            }

            reader = ImageReader.newInstance(320, 240, PixelFormat.RGBA_8888, 2);
            vd = dm.createVirtualDisplay("same-uid-private-activity-diagnose", 320, 240, 160,
                    reader.getSurface(), DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
            if (vd == null) {
                error = "display_create_rejected";
            } else {
                created = "yes";
                Display d = vd.getDisplay();
                displayId = d == null ? -1 : d.getDisplayId();
                privateDisplay = d != null && (d.getFlags() & Display.FLAG_PRIVATE) != 0 ? "yes" : "no";
                pVdInstr = preflight(am, instrumentationContext, own, displayId);
                pVdTarget = preflight(am, targetContext, own, displayId);
                if (!secondaryFeature) {
                    launch = "feature_unsupported";
                } else if (!"allowed".equals(pVdTarget)) {
                    launch = "preflight_denied";
                } else if (processUid != targetUid || resolvedUid != targetUid) {
                    launch = "uid_mismatch";
                } else if (!"yes".equals(privateDisplay)) {
                    launch = "display_not_private";
                } else {
                    // Use the documented target application context; do not try if target preflight denied.
                    try {
                        ActivityOptions options = ActivityOptions.makeBasic();
                        options.setLaunchDisplayId(displayId);
                        targetContext.startActivity(own, options.toBundle());
                        launch = "start_returned";
                        secondary = await("secondary", WAIT_MS);
                        launch = secondary.observed ? "callback_observed" : "callback_timeout";
                    } catch (SecurityException denied) {
                        launch = "security_denied"; error = "permission_denied";
                    } catch (RuntimeException rejected) {
                        launch = "runtime_rejected"; error = "runtime_rejected";
                    }
                }
                sentinel = await("sentinel", 1000L);
                secondary = await("secondary", 1000L);
            }
        } catch (SecurityException denied) { error = "permission_denied"; }
          catch (RuntimeException rejected) { error = "runtime_rejected"; }
        finally {
            if (vd != null) try { vd.release(); } catch (RuntimeException ignored) { error = "release_failed"; }
            if (reader != null) try { reader.close(); } catch (RuntimeException ignored) { error = "surface_close_failed"; }
        }
        String displayMatch = secondary.observed && secondary.display == displayId ? "yes" : "no";
        return "feature_secondary=" + yes(secondaryFeature)
                + " uid_process=" + processUid + " uid_instrumentation=" + instrumentationUid
                + " uid_target=" + targetUid + " uid_resolved=" + resolvedUid
                + " uid_process_eq_instrumentation=" + yes(processUid == instrumentationUid)
                + " uid_process_eq_target=" + yes(processUid == targetUid)
                + " uid_process_eq_resolved=" + yes(resolvedUid >= 0 && processUid == resolvedUid)
                + " context_relation=" + (instrumentationUid == targetUid ? "same_uid" : "different_uid")
                + " resolved_activity=" + resolved + " activity_enabled=" + enabled
                + " activity_exported=" + exported + " activity_resizeable=" + resizeable
                + " activity_flags=" + activityFlags
                + " preflight0_instrumentation=" + p0Instr + " preflight0_target=" + p0Target
                + " created=" + created + " private=" + privateDisplay + " virtual_display_id=" + displayId
                + " preflight_vd_instrumentation=" + pVdInstr + " preflight_vd_target=" + pVdTarget
                + " launch_result=" + launch + " sentinel_callback=" + sentinel.events
                + " sentinel_display_id=" + sentinel.display + " sentinel_task_id=" + sentinel.task
                + " secondary_callback=" + secondary.events + " secondary_display_id=" + secondary.display
                + " secondary_task_id=" + secondary.task + " display_id_match=" + displayMatch
                + " trusted_flag=no special_permissions=none input=none error=" + error;
    }

    private static String preflight(ActivityManager am, Context context, Intent intent, int displayId) {
        try { return am.isActivityStartAllowedOnDisplay(context, displayId, intent) ? "allowed" : "denied"; }
        catch (RuntimeException ignored) { return "error"; }
    }
    private static String yes(boolean value) { return value ? "yes" : "no"; }
    private static Snap await(String role, long ms) {
        long end = SystemClock.uptimeMillis() + ms;
        Snap s;
        do { s = Telemetry.latest(role); if (s.observed) return s; SystemClock.sleep(POLL_MS); }
        while (SystemClock.uptimeMillis() < end);
        return Telemetry.latest(role);
    }
}

final class Telemetry {
    private static final Map<Activity, Rec> RECORDS = new IdentityHashMap<>();
    private static int nextId;
    static synchronized void event(Activity a, String role, String event) {
        Rec r = RECORDS.get(a);
        if (r == null) { r = new Rec(role, ++nextId); RECORDS.put(a, r); }
        Display d = a.getDisplay();
        if (d != null) r.display = d.getDisplayId();
        r.task = a.getTaskId();
        if (!r.events.contains(event)) r.events.add(event);
    }
    static synchronized Snap latest(String role) {
        Rec best = null;
        for (Rec r : RECORDS.values()) if (role.equals(r.role) && (best == null || r.id > best.id)) best = r;
        return best == null ? Snap.empty() : new Snap(best);
    }
}
final class Rec {
    final String role; final int id; final ArrayList<String> events = new ArrayList<>();
    int display = -1, task = -1;
    Rec(String role, int id) { this.role = role; this.id = id; }
}
final class Snap {
    final boolean observed; final int display, task; final String events;
    Snap(Rec r) { observed = r.events.contains("created"); display = r.display; task = r.task; events = join(r.events); }
    private Snap() { observed = false; display = -1; task = -1; events = "none"; }
    static Snap empty() { return new Snap(); }
    private static String join(ArrayList<String> values) {
        StringBuilder b = new StringBuilder();
        for (String value : values) { if (b.length() > 0) b.append('+'); b.append(value); }
        return b.toString();
    }
}
