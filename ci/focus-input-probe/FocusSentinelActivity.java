package org.projetostavin.vdprobe;
import android.app.Activity;
import android.os.Bundle;
import android.view.MotionEvent;
import android.view.View;
/** Synthetic primary-display touch sink. */
public final class FocusSentinelActivity extends Activity {
 static volatile int touchUps; static volatile boolean resumed, windowFocused;
 @Override protected void onCreate(Bundle b){super.onCreate(b);touchUps=0;View v=new View(this);v.setOnTouchListener(new View.OnTouchListener(){@Override public boolean onTouch(View view,MotionEvent e){if(e.getActionMasked()==MotionEvent.ACTION_UP)touchUps++;return true;}});setContentView(v);}
 @Override protected void onResume(){super.onResume();resumed=true;}
 @Override protected void onPause(){resumed=false;super.onPause();}
 @Override public void onWindowFocusChanged(boolean f){super.onWindowFocusChanged(f);windowFocused=f;}
}
