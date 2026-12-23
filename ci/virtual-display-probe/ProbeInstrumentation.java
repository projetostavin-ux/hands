package org.projetostavin.vdprobe;
import android.app.Activity;
import android.app.ActivityManager;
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
/** Same-UID synthetic API 31 probe; no trusted flags, permissions or input injection. */
public final class ProbeInstrumentation extends Instrumentation {
 private static final long WAIT_MS=5000L, SAMPLE_MS=1000L, POLL_MS=50L;
 @Override public void onCreate(Bundle b){super.onCreate(b);start();}
 @Override public void onStart(){super.onStart();Bundle r=new Bundle();r.putString("probe",runProbe());finish(Activity.RESULT_OK,r);}
 private String runProbe(){
  Context c=getContext();DisplayManager dm=(DisplayManager)c.getSystemService(Context.DISPLAY_SERVICE);
  ImageReader reader=null;VirtualDisplay vd=null;int did=-1;
  String created="no",priv="no",preflight="not_run",launch="not_attempted",error="none";
  RecordSnap sent=RecordSnap.empty(),secondary=RecordSnap.empty();
  try{
   Intent main=new Intent(c,ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);main.putExtra("role","sentinel");startActivitySync(main);
   sent=waitFor("sentinel",WAIT_MS,true);
   reader=ImageReader.newInstance(320,240,PixelFormat.RGBA_8888,2);Surface surf=reader.getSurface();
   vd=dm.createVirtualDisplay("same-uid-private-activity-probe",320,240,160,surf,DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
   if(vd==null)error="display_create_rejected";else{
    created="yes";Display d=vd.getDisplay();did=d==null?-1:d.getDisplayId();priv=d!=null&&(d.getFlags()&Display.FLAG_PRIVATE)!=0?"yes":"no";
    Intent own=new Intent(c,ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);own.putExtra("role","secondary");
    ActivityManager am=(ActivityManager)c.getSystemService(Context.ACTIVITY_SERVICE);
    boolean allowed=am.isActivityStartAllowedOnDisplay(c,did,own);preflight=allowed?"allowed":"denied";
    if(!allowed)launch="preflight_denied";else try{
     ActivityOptions opts=ActivityOptions.makeBasic();opts.setLaunchDisplayId(did);startActivitySync(own,opts.toBundle());launch="start_returned";
    }catch(SecurityException denied){launch="security_denied";error="permission_denied";}catch(RuntimeException rejected){launch="runtime_rejected";error="runtime_rejected";}
    if("start_returned".equals(launch)){secondary=waitFor("secondary",WAIT_MS,true);launch=secondary.observed?"callback_observed":"callback_timeout";}
    sent=waitFor("sentinel",SAMPLE_MS,false);secondary=waitFor("secondary",SAMPLE_MS,false);
   }
  }catch(SecurityException denied){error="permission_denied";}catch(RuntimeException rejected){error="runtime_rejected";}
  finally{if(vd!=null)try{vd.release();}catch(RuntimeException ignored){error="release_failed";}if(reader!=null)try{reader.close();}catch(RuntimeException ignored){error="surface_close_failed";}}
  String match=secondary.observed&&secondary.displayId==did?"yes":"no";
  return "created="+created+" private="+priv+" virtual_display_id="+did+
   " sentinel_callback="+sent.events+" sentinel_display_id="+sent.displayId+" sentinel_task_id="+sent.taskId+" sentinel_instance_id="+sent.instance+
   " launch_preflight="+preflight+" secondary_result="+launch+" secondary_callback="+secondary.events+" secondary_display_id="+secondary.displayId+
   " secondary_task_id="+secondary.taskId+" secondary_instance_id="+secondary.instance+" display_id_match="+match+
   " same_uid=yes trusted_flag=no special_permissions=none input=none error="+error;
 }
 private static RecordSnap waitFor(String role,long timeout,boolean require){long end=SystemClock.uptimeMillis()+timeout;RecordSnap s;do{s=Telemetry.latest(role);if(!require||s.observed)return s;SystemClock.sleep(POLL_MS);}while(SystemClock.uptimeMillis()<end);return Telemetry.latest(role);}
}
final class ProbeActivity extends Activity{
 private String role="unknown";
 @Override protected void onCreate(Bundle b){super.onCreate(b);role=getIntent().getStringExtra("role");if(!"sentinel".equals(role)&&!"secondary".equals(role))role="unknown";Telemetry.event(this,role,"created");TextView t=new TextView(this);t.setText("SYNTHETIC PROBE / "+role+" / no input injected");setContentView(t);}
 @Override protected void onStart(){super.onStart();Telemetry.event(this,role,"started");}
 @Override protected void onResume(){super.onResume();Telemetry.event(this,role,"resumed");}
 @Override protected void onPause(){Telemetry.event(this,role,"paused");super.onPause();}
 @Override protected void onStop(){Telemetry.event(this,role,"stopped");super.onStop();}
 @Override protected void onDestroy(){Telemetry.event(this,role,"destroyed");super.onDestroy();}
 @Override public void onWindowFocusChanged(boolean f){super.onWindowFocusChanged(f);Telemetry.event(this,role,f?"focus_gained":"focus_lost");}
}
final class Telemetry{
 private static final Map<Activity,ActivityRecord> INSTANCES=new IdentityHashMap<>();private static int next=1;
 static synchronized void event(Activity a,String role,String e){ActivityRecord r=INSTANCES.get(a);if(r==null){r=new ActivityRecord(role,next++);INSTANCES.put(a,r);}Display d=a.getDisplay();if(d!=null)r.display=d.getDisplayId();r.task=a.getTaskId();if(!r.events.contains(e))r.events.add(e);}
 static synchronized RecordSnap latest(String role){ActivityRecord best=null;for(ActivityRecord r:INSTANCES.values())if(role.equals(r.role)&&(best==null||r.instance>best.instance))best=r;return best==null?RecordSnap.empty():new RecordSnap(best);}
}
final class ActivityRecord{final String role;final int instance;final ArrayList<String> events=new ArrayList<>();int display=-1,task=-1;ActivityRecord(String r,int i){role=r;instance=i;}}
final class RecordSnap{
 final boolean observed;final int displayId,taskId,instance;final String events;
 RecordSnap(ActivityRecord r){observed=r.events.contains("created");displayId=r.display;taskId=r.task;instance=r.instance;events=String.join("+",r.events);}
 private RecordSnap(){observed=false;displayId=-1;taskId=-1;instance=-1;events="none";}static RecordSnap empty(){return new RecordSnap();}
}
