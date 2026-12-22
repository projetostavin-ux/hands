package lab.hands12.isolation;

import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;

import android.app.ActivityManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.ImageReader;
import android.os.Process;
import android.view.Display;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import org.junit.runner.RunWith;

/** Diagnostic-only: never launches an activity or sends input. */
@RunWith(AndroidJUnit4.class)
public final class PermissionPolicyDiagnosticTest {
    @Test
    public void reportLaunchPolicyWithoutLaunching() throws Exception {
        Context ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();
        DisplayManager dm = (DisplayManager) ctx.getSystemService(Context.DISPLAY_SERVICE);
        ActivityManager am = (ActivityManager) ctx.getSystemService(Context.ACTIVITY_SERVICE);
        assertNotNull(dm);
        assertNotNull(am);
        ImageReader reader = ImageReader.newInstance(320, 480, PixelFormat.RGBA_8888, 2);
        VirtualDisplay vd = null;
        try {
            vd = dm.createVirtualDisplay("Hands12PolicyDiagnostic", 320, 480, 160,
                    reader.getSurface(), DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
            assertNotNull("DIAG_DISPLAY_CREATION_FAILED", vd);
            Display display = vd.getDisplay();
            assertNotNull(display);
            assertTrue("DIAG_NON_SECONDARY_DISPLAY", display.getDisplayId() > 0);
            PackageManager pm = ctx.getPackageManager();
            ComponentName component = new ComponentName(ctx, ProbeActivity.class);
            ActivityInfo info = pm.getActivityInfo(component, 0);
            Intent intent = new Intent(ctx, ProbeActivity.class);
            boolean isPrivate = (display.getFlags() & Display.FLAG_PRIVATE) != 0;
            boolean secondarySupported = pm.hasSystemFeature(
                    PackageManager.FEATURE_ACTIVITIES_ON_SECONDARY_DISPLAYS);
            boolean sameUid = Process.myUid() == ctx.getApplicationInfo().uid
                    && Process.myUid() == info.applicationInfo.uid;
            boolean embeddingPermission = ctx.checkPermission("android.permission.ACTIVITY_EMBEDDING",
                    Process.myPid(), Process.myUid()) == PackageManager.PERMISSION_GRANTED;
            boolean internalPermission = ctx.checkPermission("android.permission.INTERNAL_SYSTEM_WINDOW",
                    Process.myPid(), Process.myUid()) == PackageManager.PERMISSION_GRANTED;
            boolean allowed = am.isActivityStartAllowedOnDisplay(ctx, display.getDisplayId(), intent);
            // Deliberate diagnostic assertion: the sanitized booleans are carried via the
            // instrumented test XML even if no activity is allowed. No launch is performed.
            throw new AssertionError("DIAG_ONLY private=" + isPrivate
                    + " secondary=" + secondarySupported + " same_uid=" + sameUid
                    + " embedding_permission=" + embeddingPermission
                    + " internal_permission=" + internalPermission + " allowed=" + allowed);
        } finally {
            if (vd != null) vd.release();
            reader.close();
        }
    }
}
