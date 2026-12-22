package lab.hands12.isolation;

import android.app.Activity;
import java.util.concurrent.CountDownLatch;

/** Shared, process-local observations from the lab's own probe activity. */
public final class ProbeState {
    private ProbeState() {}

    public static volatile int observedDisplayId = -1;
    public static volatile boolean windowFocused;
    public static volatile boolean imeVisible;
    public static volatile boolean imeAcceptingText;
    public static volatile boolean imeActiveForFocus;
    public static volatile String focusedViewClass = "none";
    public static volatile Activity activity;

    public static volatile CountDownLatch created = new CountDownLatch(1);
    public static volatile CountDownLatch focusObserved = new CountDownLatch(1);
    public static volatile CountDownLatch firstDraw = new CountDownLatch(1);

    public static synchronized void reset() {
        observedDisplayId = -1;
        windowFocused = false;
        imeVisible = false;
        imeAcceptingText = false;
        imeActiveForFocus = false;
        focusedViewClass = "none";
        activity = null;
        created = new CountDownLatch(1);
        focusObserved = new CountDownLatch(1);
        firstDraw = new CountDownLatch(1);
    }

    static void onCreated(Activity instance, int displayId) {
        activity = instance;
        observedDisplayId = displayId;
        created.countDown();
    }

    static void onFocusChanged(boolean hasFocus) {
        windowFocused = hasFocus;
        focusObserved.countDown();
    }

    static void onImeObservation(boolean visible, boolean acceptingText,
                                 boolean activeForFocus, String focusClass) {
        imeVisible = visible;
        imeAcceptingText = acceptingText;
        imeActiveForFocus = activeForFocus;
        focusedViewClass = focusClass;
    }

    static void onDraw(int displayId) {
        if (displayId == observedDisplayId) {
            firstDraw.countDown();
        }
    }

    public static void finishActivity() {
        Activity current = activity;
        if (current != null) {
            current.runOnUiThread(current::finish);
        }
    }
}
