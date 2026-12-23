package org.projetostavin.publicvdprobe;
import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
import android.widget.TextView;
public final class SentinelActivity extends Activity {
 static volatile int focusLossCount;
 @Override protected void onCreate(Bundle b) { super.onCreate(b); TextView t=new TextView(this); t.setText("PRIMARY FOCUS SENTINEL — SYNTHETIC TEST ONLY"); t.setTextColor(Color.BLACK); setContentView(t); }
 @Override public void onWindowFocusChanged(boolean hasFocus) { super.onWindowFocusChanged(hasFocus); if (!hasFocus) focusLossCount++; }
}
