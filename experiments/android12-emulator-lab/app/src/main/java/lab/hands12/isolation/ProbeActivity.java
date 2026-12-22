package lab.hands12.isolation;

import android.app.Activity;
import android.content.Context;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.view.ViewTreeObserver;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.TextView;

/** Minimal activity used only to render unmistakably synthetic content on the test display. */
public final class ProbeActivity extends Activity {
    public static final String EXTRA_PROBE_COLOR = "lab.hands12.isolation.extra.PROBE_COLOR";

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().setSoftInputMode(
                WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN
                        | WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING);

        int displayId = getDisplay() == null ? -1 : getDisplay().getDisplayId();
        ProbeState.onCreated(this, displayId);

        FrameLayout root = new FrameLayout(this);
        int probeColor = getIntent().getIntExtra(EXTRA_PROBE_COLOR, Color.rgb(22, 66, 91));
        root.setBackgroundColor(probeColor);
        root.setFocusableInTouchMode(true);
        root.requestFocus();

        TextView heading = new TextView(this);
        heading.setText("SYNTHETIC DISPLAY LAB\nFocus/IME: observe only");
        heading.setTextColor(Color.WHITE);
        heading.setTextSize(20f);
        heading.setPadding(24, 32, 24, 24);
        root.addView(heading, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT));

        EditText inertField = new EditText(this);
        inertField.setHint("Disabled: no input is sent");
        inertField.setEnabled(false);
        inertField.setFocusable(false);
        inertField.setShowSoftInputOnFocus(false);
        FrameLayout.LayoutParams fieldParams = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT);
        fieldParams.topMargin = 112;
        fieldParams.leftMargin = 24;
        fieldParams.rightMargin = 24;
        root.addView(inertField, fieldParams);

        root.getViewTreeObserver().addOnDrawListener(new ViewTreeObserver.OnDrawListener() {
            private boolean reported;

            @Override
            public void onDraw() {
                if (!reported) {
                    reported = true;
                    int drawnOn = getDisplay() == null ? -1 : getDisplay().getDisplayId();
                    ProbeState.onDraw(drawnOn);
                    if (root.getViewTreeObserver().isAlive()) {
                        root.getViewTreeObserver().removeOnDrawListener(this);
                    }
                }
            }
        });
        setContentView(root);
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        ProbeState.onFocusChanged(hasFocus);
        if (!hasFocus) {
            return;
        }

        View decor = getWindow().getDecorView();
        View focused = getCurrentFocus();
        String focusClass = focused == null ? "none" : focused.getClass().getName();
        boolean imeVisible = false;
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsets insets = decor.getRootWindowInsets();
            imeVisible = insets != null && insets.isVisible(WindowInsets.Type.ime());
        }
        InputMethodManager imm = (InputMethodManager)
                getSystemService(Context.INPUT_METHOD_SERVICE);
        boolean accepting = imm != null && imm.isAcceptingText();
        boolean active = imm != null && focused != null && imm.isActive(focused);
        ProbeState.onImeObservation(imeVisible, accepting, active, focusClass);
    }
}
