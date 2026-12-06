package id.homespace.app;

import androidx.annotation.NonNull;

import com.google.firebase.messaging.RemoteMessage;

import java.util.Map;

/**
 * Menggantikan MessagingService bawaan plugin push (yang dihapus lewat manifest),
 * tetap meneruskan semua pesan ke JavaScript, plus menyalakan alarm SOS
 * yang terus berbunyi walau aplikasi sedang ditutup.
 */
public class HsMessagingService extends com.capacitorjs.plugins.pushnotifications.MessagingService {
    @Override
    public void onMessageReceived(@NonNull RemoteMessage remoteMessage) {
        super.onMessageReceived(remoteMessage);
        try {
            getSharedPreferences("hs_push", MODE_PRIVATE).edit().putLong("last", System.currentTimeMillis()).apply();
        } catch (Exception ignored) {}
        try {
            Map<String, String> d = remoteMessage.getData();
            if (d != null && "sos".equals(d.get("kind"))) SosAlarm.start(this, d.get("title"), d.get("body"));
        } catch (Exception ignored) {}
    }
}
