package org.projetostavin.vdprobe;
import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
public final class ProbeActivity extends Activity {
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
