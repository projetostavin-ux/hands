package lab.hands12.isolation;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNotEquals;
import static org.junit.Assert.assertTrue;

import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.content.Context;
import android.content.Intent;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.Image;
import android.media.ImageReader;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.Display;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.view.Surface;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.nio.ByteBuffer;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.atomic.AtomicReference;

@RunWith(AndroidJUnit4.class)
public final class VirtualDisplayRenderTest {
    private static final String TAG = "Hands12Lab";
    private static final int WIDTH = 320;
    private static final int HEIGHT = 480;
    private static final int DENSITY_DPI = 160;

    @Test
    public void rendersProbeOnOwnContentDisplaySurface() throws Exception {
        Context target = InstrumentationRegistry.getInstrumentation().getTargetContext();
        DisplayManager manager = (DisplayManager) target.getSystemService(Context.DISPLAY_SERVICE);
        assertNotNull("DisplayManager unavailable; refusing to continue", manager);

        ImageReader reader = ImageReader.newInstance(
                WIDTH, HEIGHT, PixelFormat.RGBA_8888, 3);
        CountDownLatch renderedProbeFrame = new CountDownLatch(1);
        AtomicReference<String> sample = new AtomicReference<>("unavailable");
        Handler mainHandler = new Handler(Looper.getMainLooper());
        ThreadLocalRandom random = ThreadLocalRandom.current();
        int probeColor = Color.rgb(random.nextInt(32, 224),
                random.nextInt(32, 224), random.nextInt(32, 224));

        VirtualDisplay virtualDisplay = null;
        try {
            int flags = DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY;
            virtualDisplay = manager.createVirtualDisplay(
                    "Hands12SyntheticRender", WIDTH, HEIGHT, DENSITY_DPI,
                    reader.getSurface(), flags);
            assertNotNull("OWN_CONTENT_ONLY display creation failed; no fallback is attempted",
                    virtualDisplay);

            int displayId = virtualDisplay.getDisplay().getDisplayId();
            assertTrue("Refusing default/invalid display id " + displayId, displayId > 0);
            assertNotEquals("Refusing display id 0", Display.DEFAULT_DISPLAY, displayId);
            Display resolved = manager.getDisplay(displayId);
            assertNotNull("Created display vanished; refusing to fall back", resolved);
            assertTrue("Created display is invalid; refusing to fall back", resolved.isValid());

            // Install the listener only after the requested display is known. A frame counts
            // only when it contains the probe's distinctive root color at a stable, unobstructed
            // location; mere arrival of any correctly-sized (possibly blank/stale) frame is not
            // evidence that this Activity rendered into the display Surface.
            reader.setOnImageAvailableListener(source -> {
                Image image = null;
                try {
                    image = source.acquireLatestImage();
                    if (image == null) return;
                    if (ProbeState.observedDisplayId == displayId
                            && ProbeState.firstDraw.getCount() == 0
                            && image.getWidth() == WIDTH && image.getHeight() == HEIGHT) {
                        String pixel = readProbeBackgroundPixel(image, probeColor);
                        if (pixel != null) {
                            sample.set(pixel);
                            renderedProbeFrame.countDown();
                        }
                    }
                } catch (IllegalStateException ignored) {
                    // A closing reader is not evidence; the awaited probe frame remains unsatisfied.
                } finally {
                    if (image != null) image.close();
                }
            }, mainHandler);

            Intent intent = new Intent(target, ProbeActivity.class);
            intent.putExtra(ProbeActivity.EXTRA_PROBE_COLOR, probeColor);
            ActivityManager activities = (ActivityManager) target.getSystemService(Context.ACTIVITY_SERVICE);
            assertNotNull("ActivityManager unavailable; refusing to continue", activities);
            boolean allowed = activities.isActivityStartAllowedOnDisplay(target, displayId, intent);
            assertTrue("Framework denied this activity on the synthetic display; not launching",
                    allowed);

            ProbeState.reset();
            ActivityOptions options = ActivityOptions.makeBasic();
            options.setLaunchDisplayId(displayId);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_MULTIPLE_TASK);
            // The only start call is explicit, pre-authorized, and carries this display id.
            // No retry without options and no default-display fallback exists in this test.
            target.startActivity(intent, options.toBundle());

            assertTrue("Probe activity did not report creation on requested display",
                    ProbeState.created.await(10, TimeUnit.SECONDS));
            assertEquals("Activity landed on a different display; render check invalid",
                    displayId, ProbeState.observedDisplayId);
            assertTrue("Probe activity did not draw on requested display",
                    ProbeState.firstDraw.await(10, TimeUnit.SECONDS));
            assertTrue("ImageReader received no post-draw frame matching the probe color",
                    renderedProbeFrame.await(10, TimeUnit.SECONDS));

            // Focus and IME checks are telemetry only: no focus injection, text entry, or
            // request to show/switch an IME is made, and these readings do not prove isolation.
            ProbeState.focusObserved.await(2, TimeUnit.SECONDS);
            Log.i(TAG, "displayId=" + displayId
                    + " requestedFlag=OWN_CONTENT_ONLY activityAllowed=" + allowed
                    + " activityDisplayId=" + ProbeState.observedDisplayId
                    + " windowFocused=" + ProbeState.windowFocused
                    + " focusedView=" + ProbeState.focusedViewClass
                    + " imeVisible=" + ProbeState.imeVisible
                    + " imeAcceptingText=" + ProbeState.imeAcceptingText
                    + " imeActiveForFocus=" + ProbeState.imeActiveForFocus
                    + " frame=" + WIDTH + "x" + HEIGHT
                    + " probeBackgroundPixelRGBA=" + sample.get());
        } finally {
            ProbeState.finishActivity();
            InstrumentationRegistry.getInstrumentation().waitForIdleSync();
            if (virtualDisplay != null) virtualDisplay.release();
            reader.close();
        }
    }

    /** Return the sampled pixel only when it matches this run's randomized probe color. */
    private static String readProbeBackgroundPixel(Image image, int probeColor) {
        final int x = 8;
        final int y = 200;
        final int tolerance = 8;
        Image.Plane[] planes = image.getPlanes();
        if (planes.length == 0) return null;
        Image.Plane plane = planes[0];
        ByteBuffer bytes = plane.getBuffer();
        int pixelStride = plane.getPixelStride();
        int rowStride = plane.getRowStride();
        if (pixelStride < 4 || rowStride <= 0) return null;
        long offsetLong = (long) y * rowStride + (long) x * pixelStride;
        if (offsetLong < 0 || offsetLong + 4 > bytes.limit()) return null;
        long absoluteOffset = bytes.position() + offsetLong;
        if (absoluteOffset + 4 > bytes.limit()) return null;
        int offset = (int) absoluteOffset;
        int r = bytes.get(offset) & 0xff;
        int g = bytes.get(offset + 1) & 0xff;
        int b = bytes.get(offset + 2) & 0xff;
        int a = bytes.get(offset + 3) & 0xff;
        if (Math.abs(r - Color.red(probeColor)) > tolerance
                || Math.abs(g - Color.green(probeColor)) > tolerance
                || Math.abs(b - Color.blue(probeColor)) > tolerance || a < 240) {
            return null;
        }
        return String.format("%02x%02x%02x%02x", r, g, b, a);
    }
}
