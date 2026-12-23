package org.projetostavin.vdprobe;
import android.app.Activity;
import android.os.Bundle;
import android.view.Display;
import android.widget.TextView;
public final class ProbeActivity extends Activity {
 private String role="unknown";
 @Override protected void onCreate(Bundle b){super.onCreate(b);role=getIntent().getStringExtra("role");if(!"sentinel".equals(role)&&!"secondary".equals(role))role="unknown";Telemetry.event(this,role,"created");TextView t=new TextView(this);t.setText("Synthetic probe / "+role+" / no injected input");setContentView(t);}
 @Override protected void onStart(){super.onStart();Telemetry.event(this,role,"started");}
 @Override protected void onResume(){super.onResume();Telemetry.event(this,role,"resumed");}
 @Override protected void onPause(){Telemetry.event(this,role,"paused");super.onPause();}
 @Override protected void onStop(){Telemetry.event(this,role,"stopped");super.onStop();}
 @Override protected void onDestroy(){Telemetry.event(this,role,"destroyed");super.onDestroy();}
 @Override public void onWindowFocusChanged(boolean f){super.onWindowFocusChanged(f);Telemetry.event(this,role,f?"focus_gained":"focus_lost");}
}
