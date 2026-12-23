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
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.Map;
public final class ProbeInstrumentation extends Instrumentation {
 private static final long WAIT_MS=5000L,POLL_MS=50L;
 @Override public void onCreate(Bundle b){super.onCreate(b);start();}
 @Override public void onStart(){super.onStart();Bundle r=new Bundle();r.putString("probe",runProbe());finish(Activity.RESULT_OK,r);}
 private String runProbe(){Context c=getContext();DisplayManager dm=(DisplayManager)c.getSystemService(Context.DISPLAY_SERVICE);ImageReader reader=null;VirtualDisplay vd=null;int did=-1;String created="no",priv="no",pre="not_run",launch="not_attempted",err="none";Snap sent=Snap.empty(),sec=Snap.empty();
  try{Intent si=new Intent(c,ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);si.putExtra("role","sentinel");startActivitySync(si);sent=await("sentinel",WAIT_MS);
   reader=ImageReader.newInstance(320,240,PixelFormat.RGBA_8888,2);vd=dm.createVirtualDisplay("same-uid-private-activity-probe",320,240,160,reader.getSurface(),DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
   if(vd==null)err="display_create_rejected";else{created="yes";Display d=vd.getDisplay();did=d==null?-1:d.getDisplayId();priv=d!=null&&(d.getFlags()&Display.FLAG_PRIVATE)!=0?"yes":"no";
    Intent own=new Intent(c,ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);own.putExtra("role","secondary");ActivityManager am=(ActivityManager)c.getSystemService(Context.ACTIVITY_SERVICE);boolean allowed=am.isActivityStartAllowedOnDisplay(c,did,own);pre=allowed?"allowed":"denied";
    if(!allowed)launch="preflight_denied";else try{ActivityOptions o=ActivityOptions.makeBasic();o.setLaunchDisplayId(did);startActivitySync(own,o.toBundle());launch="start_returned";}catch(SecurityException x){launch="security_denied";err="permission_denied";}catch(RuntimeException x){launch="runtime_rejected";err="runtime_rejected";}
    if("start_returned".equals(launch)){sec=await("secondary",WAIT_MS);launch=sec.observed?"callback_observed":"callback_timeout";}sent=await("sentinel",1000);sec=await("secondary",1000);
   }
  }catch(SecurityException x){err="permission_denied";}catch(RuntimeException x){err="runtime_rejected";}finally{if(vd!=null)try{vd.release();}catch(RuntimeException x){err="release_failed";}if(reader!=null)try{reader.close();}catch(RuntimeException x){err="surface_close_failed";}}
  String match=sec.observed&&sec.display==did?"yes":"no";
  return "created="+created+" private="+priv+" virtual_display_id="+did+" sentinel_callback="+sent.events+" sentinel_display_id="+sent.display+" sentinel_task_id="+sent.task+" sentinel_instance_id="+sent.instance+" launch_preflight="+pre+" secondary_result="+launch+" secondary_callback="+sec.events+" secondary_display_id="+sec.display+" secondary_task_id="+sec.task+" secondary_instance_id="+sec.instance+" display_id_match="+match+" same_uid=yes trusted_flag=no special_permissions=none input=none error="+err;
 }
 private static Snap await(String role,long ms){long end=SystemClock.uptimeMillis()+ms;Snap s;do{s=Telemetry.latest(role);if(s.observed)return s;SystemClock.sleep(POLL_MS);}while(SystemClock.uptimeMillis()<end);return Telemetry.latest(role);}
}
final class Telemetry {private static final Map<Activity,Rec> M=new IdentityHashMap<>();private static int n=0;static synchronized void event(Activity a,String role,String e){Rec r=M.get(a);if(r==null){r=new Rec(role,++n);M.put(a,r);}Display d=a.getDisplay();if(d!=null)r.display=d.getDisplayId();r.task=a.getTaskId();if(!r.events.contains(e))r.events.add(e);}static synchronized Snap latest(String role){Rec best=null;for(Rec r:M.values())if(role.equals(r.role)&&(best==null||r.id>best.id))best=r;return best==null?Snap.empty():new Snap(best);}}
final class Rec{final String role;final int id;final ArrayList<String> events=new ArrayList<>();int display=-1,task=-1;Rec(String r,int i){role=r;id=i;}}
final class Snap{final boolean observed;final int display,task,instance;final String events;Snap(Rec r){observed=r.events.contains("created");display=r.display;task=r.task;instance=r.id;events=String.join("+",r.events);}private Snap(){observed=false;display=-1;task=-1;instance=-1;events="none";}static Snap empty(){return new Snap();}}
