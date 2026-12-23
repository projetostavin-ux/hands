package org.projetostavin.publicvdprobe;
import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
import android.widget.TextView;
public final class TargetActivity extends Activity {
 static volatile boolean resumed;
 static volatile int observedDisplayId=-1;
 static volatile TargetActivity current;
 static void reset(){resumed=false;observedDisplayId=-1;current=null;}
 @Override protected void onCreate(Bundle b){super.onCreate(b);current=this;observedDisplayId=getDisplay()==null?-1:getDisplay().getDisplayId();TextView t=new TextView(this);t.setText("SYNTHETIC SECONDARY DISPLAY TEST");t.setTextColor(Color.BLACK);setContentView(t);}
 @Override protected void onResume(){super.onResume();observedDisplayId=getDisplay()==null?-1:getDisplay().getDisplayId();resumed=true;}
 @Override protected void onDestroy(){resumed=false;current=null;super.onDestroy();}
}
