package id.homespace.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;

import androidx.core.app.NotificationCompat;

/**
 * Alarm SOS keluarga: notifikasi "insistent" — suara alarm & getar berulang terus
 * sampai anggota menekan "Matikan" (atau membuka app lalu mematikannya).
 * Dikendalikan sistem Android, jadi tetap berbunyi walau app ditutup.
 */
public class SosAlarm {
    static final String CH = "hs_sos_v1";
    static final int ID = 7777;
    static final long[] PATTERN = {0, 900, 400, 900, 400, 900, 1200};

    static void ensureChannel(Context c, NotificationManager nm) {
        if (Build.VERSION.SDK_INT < 26 || nm.getNotificationChannel(CH) != null) return;
        NotificationChannel ch = new NotificationChannel(CH, "SOS darurat keluarga", NotificationManager.IMPORTANCE_HIGH);
        ch.setDescription("Alarm berbunyi terus sampai dimatikan saat ada anggota keluarga mengirim SOS");
        Uri u = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM);
        if (u == null) u = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE);
        ch.setSound(u, new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
        ch.enableVibration(true);
        ch.setVibrationPattern(PATTERN);
        ch.setBypassDnd(true);
        ch.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        nm.createNotificationChannel(ch);
    }

    static void start(Context c, String title, String body) {
        try {
            NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            ensureChannel(c, nm);
            int fl = Build.VERSION.SDK_INT >= 23 ? PendingIntent.FLAG_IMMUTABLE : 0;
            Intent open = new Intent(Intent.ACTION_VIEW, Uri.parse("id.homespace.app://alarm/sos"));
            open.setClass(c, MainActivity.class);
            open.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
            PendingIntent piOpen = PendingIntent.getActivity(c, 7771, open, fl | PendingIntent.FLAG_UPDATE_CURRENT);
            Intent stop = new Intent(c, SosStopReceiver.class);
            PendingIntent piStop = PendingIntent.getBroadcast(c, 7772, stop, fl | PendingIntent.FLAG_UPDATE_CURRENT);
            String t = title == null || title.isEmpty() ? "🆘 SOS keluarga" : title;
            String b = body == null ? "" : body;
            Uri u = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM);
            NotificationCompat.Builder nb = new NotificationCompat.Builder(c, CH)
                    .setSmallIcon(android.R.drawable.stat_sys_warning)
                    .setContentTitle(t)
                    .setContentText(b)
                    .setStyle(new NotificationCompat.BigTextStyle().bigText(b))
                    .setPriority(NotificationCompat.PRIORITY_MAX)
                    .setCategory(NotificationCompat.CATEGORY_ALARM)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setOngoing(true)
                    .setAutoCancel(false)
                    .setSound(u)
                    .setVibrate(PATTERN)
                    .setContentIntent(piOpen)
                    .addAction(android.R.drawable.ic_lock_silent_mode, "Matikan alarm", piStop)
                    .addAction(android.R.drawable.ic_menu_view, "Buka", piOpen);
            Notification n = nb.build();
            n.flags |= Notification.FLAG_INSISTENT;
            nm.notify(ID, n);
        } catch (Exception ignored) {}
    }

    static void stop(Context c) {
        try {
            NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm != null) nm.cancel(ID);
        } catch (Exception ignored) {}
    }
}
