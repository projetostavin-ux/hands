package org.projetostavin.publicvddiag;
import android.app.Activity; import android.os.Bundle; import android.widget.TextView;
public final class SentinelActivity extends Activity { @Override protected void onCreate(Bundle b){super.onCreate(b);TextView t=new TextView(this);t.setText("PRIMARY SYNTHETIC SENTINEL");setContentView(t);} }
