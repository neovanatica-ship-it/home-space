package id.homespace.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Tombol "Matikan alarm" pada notifikasi SOS. */
public class SosStopReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        SosAlarm.stop(context);
    }
}
