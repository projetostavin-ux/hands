package org.projetostavin.presentationprobe;

import android.app.Activity;
import android.app.Instrumentation;
import android.app.Presentation;
import android.content.Context;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.Image;
import android.media.ImageReader;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Display;
import android.view.Gravity;
import android.widget.TextView;
import java.nio.ByteBuffer;

/** Synthetic-only API 31 probe. Never launches another app or injects input. */
public final class ProbeInstrumentation extends Instrumentation {
  @Override public void onCreate(Bundle b) { super.onCreate(b); start(); }
  @Override public void onStart() { super.onStart(); Bundle b=new Bundle(); b.putString("probe", probe()); finish(Activity.RESULT_OK,b); }
  private String yn(boolean b) { return b ? "yes" : "no"; }
  private boolean greenPixel(ImageReader reader) {
    Image image=null;
    try {
      image=reader.acquireLatestImage(); if(image==null) return false;
      Image.Plane p=image.getPlanes()[0]; ByteBuffer buf=p.getBuffer();
      int x=4,y=4, off=y*p.getRowStride()+x*p.getPixelStride();
      if(off+3>=buf.limit()) return false;
      int r=buf.get(off)&255, g=buf.get(off+1)&255, bl=buf.get(off+2)&255, a=buf.get(off+3)&255;
      return g>180 && r<50 && bl<50 && a>180;
    } catch(RuntimeException e) { return false; }
    finally { if(image!=null) image.close(); }
  }
  private String probe() {
    String stage="start", error="none", create="not_attempted", shown="not_attempted";
    int displayId=-1; boolean f0=false,f1=false,f2=false,f3=false,f4=false,f5=false,pixels=false;
    ImageReader reader=null; VirtualDisplay vd=null; Presentation pres=null; SentinelActivity sentinel=null;
    try {
      stage="sentinel_start";
      sentinel=(SentinelActivity)startActivitySync(new android.content.Intent(getTargetContext(),SentinelActivity.class).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK));
      waitForIdleSync(); SystemClock.sleep(200); f0=sentinel.hasWindowFocus();
      stage="surface_create"; reader=ImageReader.newInstance(240,160,PixelFormat.RGBA_8888,3);
      stage="virtual_display_create";
      vd=((DisplayManager)getTargetContext().getSystemService(Context.DISPLAY_SERVICE)).createVirtualDisplay("synthetic-owned-presentation",240,160,160,reader.getSurface(),DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY|DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION);
      if(vd==null) throw new IllegalStateException("no_display"); create="created";
      Display d=vd.getDisplay(); if(d==null || d.getDisplayId()==Display.DEFAULT_DISPLAY) throw new IllegalStateException("invalid_display"); displayId=d.getDisplayId();
      f1=sentinel.hasWindowFocus(); stage="presentation_construct";
      final Presentation[] holder=new Presentation[1]; final SentinelActivity s=sentinel;
      runOnMainSync(new Runnable(){ public void run(){
        holder[0]=new Presentation(s,d); TextView v=new TextView(holder[0].getContext());
        v.setText("SYNTHETIC ONLY"); v.setGravity(Gravity.CENTER); v.setBackgroundColor(0xff00ff00);
        holder[0].setContentView(v);
      }}); pres=holder[0]; f2=sentinel.hasWindowFocus();
      stage="presentation_show";
      final Presentation toShow=pres; final boolean[] focused={false};
      runOnMainSync(new Runnable(){ public void run(){ toShow.show(); focused[0]=s.hasWindowFocus(); }});
      shown=pres.isShowing()?"shown":"not_showing"; f3=focused[0];
      stage="frame_wait"; long until=SystemClock.uptimeMillis()+2500;
      while(SystemClock.uptimeMillis()<until && !pixels){ SystemClock.sleep(100); pixels=greenPixel(reader); }
      waitForIdleSync(); f4=sentinel.hasWindowFocus();
      if(!pixels) throw new IllegalStateException("synthetic_pixels_not_observed");
      stage="dismiss"; final Presentation toClose=pres; final boolean[] closeFocus={false};
      runOnMainSync(new Runnable(){ public void run(){ toClose.dismiss(); closeFocus[0]=s.hasWindowFocus(); }});
      f5=closeFocus[0]; if(!f5) throw new IllegalStateException("focus_lost_on_dismiss");
      stage="done";
    } catch(SecurityException e) { error="SecurityException"; }
      catch(RuntimeException e) { error="RuntimeException"; }
    finally {
      if(pres!=null) try { final Presentation q=pres; runOnMainSync(new Runnable(){public void run(){if(q.isShowing())q.dismiss();}}); } catch(RuntimeException ignored){}
      if(vd!=null) try { vd.release(); } catch(RuntimeException ignored){}
      if(reader!=null) try { reader.close(); } catch(RuntimeException ignored){}
      if(sentinel!=null) try { sentinel.finish(); } catch(RuntimeException ignored){}
    }
    return "stage="+stage+" error="+error+" display_create="+create+" presentation="+shown+" display_id="+(displayId<0?"none":displayId)+" focus_before="+yn(f0)+" focus_after_display="+yn(f1)+" focus_before_show="+yn(f2)+" focus_during_show="+yn(f3)+" focus_after_frame="+yn(f4)+" focus_after_dismiss="+yn(f5)+" pixels="+yn(pixels)+" launch=not_attempted input=not_injected";
  }
}
