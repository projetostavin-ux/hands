package org.projetostavin.presentationprobe;
import android.app.Activity; import android.os.Bundle; import android.graphics.Color; import android.widget.TextView;
public final class SentinelActivity extends Activity { protected void onCreate(Bundle b){super.onCreate(b);TextView v=new TextView(this);v.setText("PRIMARY DISPLAY SENTINEL");v.setBackgroundColor(Color.BLUE);setContentView(v);} }
