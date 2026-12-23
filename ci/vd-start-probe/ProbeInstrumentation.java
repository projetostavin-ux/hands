package org.projetostavin.vdstart;
import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.os.Build;
import android.os.Bundle;
import android.view.Display;
public final class ProbeInstrumentation extends Instrumentation {
  @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
  @Override public void onStart() {
    super.onStart(); Bundle result = new Bundle(); result.putString("probe", runProbe()); finish(Activity.RESULT_OK, result);
  }
  private String runProbe() {
    final int api = Build.VERSION.SDK_INT;
    int id = -1, actual = -1; String priv = "no", pre = "not_run", launch = "not_attempted", opened = "no", match = "unknown", outcome;
    VirtualDisplay vd = null; Instrumentation.ActivityMonitor monitor = null;
    try {
      if (api != 31) return report(api, "api_mismatch", id, priv, pre, launch, opened, id, actual, match);
      Context c = getTargetContext();
      DisplayManager dm = (DisplayManager)c.getSystemService(Context.DISPLAY_SERVICE);
      vd = dm.createVirtualDisplay("vd-start-probe", 320, 240, 160, null,
          DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY | DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION);
      if (vd == null || vd.getDisplay() == null) return report(api, "display_create_failed", id, priv, pre, launch, opened, id, actual, match);
      Display d = vd.getDisplay(); id = d.getDisplayId();
      priv = (d.getFlags() & Display.FLAG_PRIVATE) != 0 ? "yes" : "no";
      if (id <= Display.DEFAULT_DISPLAY || !"yes".equals(priv)) return report(api, "display_not_private", id, priv, pre, launch, opened, id, actual, match);
      Intent intent = new Intent(c, ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      ActivityManager am = (ActivityManager)c.getSystemService(Context.ACTIVITY_SERVICE);
      final boolean allowed;
      try { allowed = am.isActivityStartAllowedOnDisplay(c, id, intent); }
      catch (SecurityException e) { pre = "error"; return report(api, "preflight_error", id, priv, pre, launch, opened, id, actual, match); }
      catch (RuntimeException e) { pre = "error"; return report(api, "preflight_error", id, priv, pre, launch, opened, id, actual, match); }
      pre = allowed ? "allowed" : "denied";
      if (!allowed) return report(api, "preflight_denied", id, priv, pre, launch, opened, id, actual, match);
      monitor = new Instrumentation.ActivityMonitor(ProbeActivity.class.getName(), null, false); addMonitor(monitor);
      ActivityOptions opts = ActivityOptions.makeBasic(); opts.setLaunchDisplayId(id);
      try { c.startActivity(intent, opts.toBundle()); launch = "start_returned"; }
      catch (SecurityException e) { launch = "security_denied"; return report(api, "launch_security_denied", id, priv, pre, launch, opened, id, actual, match); }
      catch (RuntimeException e) { launch = "runtime_rejected"; return report(api, "launch_runtime_rejected", id, priv, pre, launch, opened, id, actual, match); }
      Activity a = monitor.waitForActivityWithTimeout(5000L);
      if (!(a instanceof ProbeActivity)) return report(api, "activity_not_observed", id, priv, pre, launch, opened, id, actual, match);
      opened = "yes"; Display ad = a.getDisplay(); actual = ad == null ? -1 : ad.getDisplayId();
      match = actual == id ? "yes" : "no"; outcome = "yes".equals(match) ? "activity_opened" : "activity_display_mismatch";
      return report(api, outcome, id, priv, pre, launch, opened, id, actual, match);
    } catch (SecurityException e) { outcome = "runtime_error"; }
      catch (RuntimeException e) { outcome = "runtime_error"; }
    finally {
      if (monitor != null) { try { removeMonitor(monitor); } catch (RuntimeException ignored) { } }
      if (vd != null) { try { vd.release(); } catch (RuntimeException ignored) { } }
    }
    return report(api, outcome, id, priv, pre, launch, opened, id, actual, match);
  }
  private static String report(int api, String outcome, int id, String priv, String pre, String launch, String opened, int requested, int actual, String match) {
    return "api="+api+" outcome="+outcome+" display_id="+id+" private="+priv+" preflight="+pre+" launch="+launch+" opened="+opened+" requested="+requested+" actual="+actual+" match="+match;
  }
}
