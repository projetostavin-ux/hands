package org.projetostavin.vdprobe;

import android.app.Activity;
import android.os.Bundle;

/** Single primary-display sentinel instance; no touch injection is performed by this probe. */
public final class FocusSentinelActivity extends Activity {
    private volatile boolean resumed;
    private volatile boolean windowFocused;

    @Override protected void onCreate(Bundle state) { super.onCreate(state); }
    @Override protected void onResume() { super.onResume(); resumed = true; }
    @Override protected void onPause() { resumed = false; super.onPause(); }
    @Override public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        windowFocused = focused;
    }

    boolean isResumedForProbe() { return resumed; }
    boolean isWindowFocused() { return windowFocused; }
}
