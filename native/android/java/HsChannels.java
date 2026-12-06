package id.homespace.app;

import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;

/**
 * Kanal notifikasi dibuat langsung oleh native saat app dibuka, dengan suara & getar yang pasti benar.
 * (Kanal Android tidak bisa diubah setelah dibuat — karena itu memakai id baru: hs_chat2, hs_push3.)
 */
public class HsChannels {
    static final String NATIVE_VERSION = "0.19";
    static final long[] VIB_CHAT = {0, 220, 120, 220};
    static final long[] VIB_PUSH = {0, 300, 150, 300};

    static void ensure(Context c) {
        if (Build.VERSION.SDK_INT < 26) return;
        try {
            NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            AudioAttributes aa = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build();
            if (nm.getNotificationChannel("hs_chat2") == null) {
                NotificationChannel ch = new NotificationChannel("hs_chat2", "Chat keluarga", NotificationManager.IMPORTANCE_HIGH);
                ch.setDescription("Suara & getar setiap ada chat atau pengumuman baru");
                int raw = c.getResources().getIdentifier("hs_chat", "raw", c.getPackageName());
                Uri u = raw != 0 ? Uri.parse("android.resource://" + c.getPackageName() + "/" + raw)
                                 : RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
                ch.setSound(u, aa);
                ch.enableVibration(true);
                ch.setVibrationPattern(VIB_CHAT);
                ch.enableLights(true);
                nm.createNotificationChannel(ch);
            }
            if (nm.getNotificationChannel("hs_push3") == null) {
                NotificationChannel ch = new NotificationChannel("hs_push3", "Pemberitahuan keluarga", NotificationManager.IMPORTANCE_HIGH);
                ch.setDescription("Pemberitahuan orang tua, check-in, tagihan & kontrol");
                ch.setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION), aa);
                ch.enableVibration(true);
                ch.setVibrationPattern(VIB_PUSH);
                nm.createNotificationChannel(ch);
            }
            SosAlarm.ensureChannel(c, nm);
        } catch (Exception ignored) {}
    }
}
