package id.homespace.app;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;

import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

import org.json.JSONArray;
import org.json.JSONObject;

/** Jembatan JavaScript ↔ native untuk Kontrol Orang Tua (dipakai di HP anak). */
@CapacitorPlugin(name = "ParentalControl")
public class ParentalControlPlugin extends Plugin {

    /** Info untuk layar "Cek notifikasi": versi native, izin, kanal, optimasi baterai. */
    @PluginMethod
    public void notifInfo(PluginCall call) {
        JSObject r = new JSObject();
        Context c = getContext();
        r.put("native", HsChannels.NATIVE_VERSION);
        try { r.put("enabled", androidx.core.app.NotificationManagerCompat.from(c).areNotificationsEnabled()); } catch (Exception e) { r.put("enabled", true); }
        r.put("lastPush", c.getSharedPreferences("hs_push", Context.MODE_PRIVATE).getLong("last", 0));
        r.put("rawSound", c.getResources().getIdentifier("hs_chat", "raw", c.getPackageName()) != 0);
        try {
            android.os.PowerManager pm = (android.os.PowerManager) c.getSystemService(Context.POWER_SERVICE);
            r.put("batteryFree", android.os.Build.VERSION.SDK_INT < 23 || (pm != null && pm.isIgnoringBatteryOptimizations(c.getPackageName())));
        } catch (Exception e) { r.put("batteryFree", false); }
        JSArray chs = new JSArray();
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            HsChannels.ensure(c);
            android.app.NotificationManager nm = (android.app.NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            for (String id : new String[]{"hs_chat2", "hs_push3", "hs_sos_v1"}) {
                android.app.NotificationChannel ch = nm == null ? null : nm.getNotificationChannel(id);
                JSObject o = new JSObject();
                o.put("id", id);
                o.put("exists", ch != null);
                if (ch != null) {
                    o.put("importance", ch.getImportance());
                    o.put("sound", ch.getSound() != null);
                    o.put("vibrate", ch.shouldVibrate());
                }
                chs.put(o);
            }
        }
        r.put("channels", chs);
        call.resolve(r);
    }

    @PluginMethod
    public void openNotifSettings(PluginCall call) {
        HsProtect.allowSettings(getContext());
        try {
            Intent i = new Intent("android.settings.APP_NOTIFICATION_SETTINGS");
            i.putExtra("android.provider.extra.APP_PACKAGE", getContext().getPackageName());
            i.putExtra("app_package", getContext().getPackageName());
            i.putExtra("app_uid", getContext().getApplicationInfo().uid);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(i);
        } catch (Exception e) {
            Intent i = new Intent("android.settings.APPLICATION_DETAILS_SETTINGS", android.net.Uri.parse("package:" + getContext().getPackageName()));
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(i);
        }
        call.resolve();
    }

    @PluginMethod
    public void openBatterySettings(PluginCall call) {
        HsProtect.allowSettings(getContext());
        try {
            Intent i = new Intent("android.settings.IGNORE_BATTERY_OPTIMIZATION_SETTINGS");
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(i);
        } catch (Exception e) {
            Intent i = new Intent("android.settings.APPLICATION_DETAILS_SETTINGS", android.net.Uri.parse("package:" + getContext().getPackageName()));
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(i);
        }
        call.resolve();
    }

    @PluginMethod
    public void sosAlarm(PluginCall call) {
        SosAlarm.start(getContext(), call.getString("title", "🆘 SOS keluarga"), call.getString("body", ""));
        call.resolve();
    }

    @PluginMethod
    public void sosStop(PluginCall call) {
        SosAlarm.stop(getContext());
        call.resolve();
    }

    @PluginMethod
    public void status(PluginCall call) {
        Context c = getContext();
        SharedPreferences sp = GuardCore.prefs(c);
        JSObject o = new JSObject();
        try {
            JSONObject p = GuardCore.perms(c);
            o.put("usageAccess", p.optBoolean("usage"));
            o.put("accessibility", p.optBoolean("accessibility"));
            o.put("location", p.optBoolean("location"));
            o.put("bgLocation", p.optBoolean("bgLocation"));
            o.put("notifications", p.optBoolean("notifications"));
            o.put("admin", p.optBoolean("admin"));
            o.put("protect", HsProtect.on(c));
            o.put("model", Build.MANUFACTURER + " " + Build.MODEL);
            o.put("android", Build.VERSION.RELEASE);
            o.put("deviceId", sp.getString("device", null));
            o.put("paired", sp.getString("secret", null) != null);
            o.put("lastSync", sp.getLong("syncAt", 0));
            o.put("serviceRunning", GuardService.instance != null);
            JSONObject b = GuardCore.battery(c);
            o.put("battery", b.opt("battery"));
        } catch (Exception ignored) {}
        call.resolve(o);
    }

    @PluginMethod
    public void configure(PluginCall call) {
        String url = call.getString("url"), anon = call.getString("anon"), dev = call.getString("deviceId"), sec = call.getString("secret");
        if (url == null || anon == null || dev == null || sec == null) {
            call.reject("Data pasangan perangkat tidak lengkap");
            return;
        }
        GuardCore.prefs(getContext()).edit()
                .putString("url", url).putString("anon", anon).putString("device", dev).putString("secret", sec)
                .putString("appVersion", call.getString("appVersion", ""))
                .putBoolean("needApps", true).putLong("histAt", 0).apply();
        GuardCore.syncAsync(getContext());
        call.resolve();
    }

    @PluginMethod
    public void unpair(PluginCall call) {
        Context c = getContext();
        if (HsProtect.on(c) && !"ok".equals(HsProtect.tryCode(c, call.getString("code")))) {
            call.reject("Perlu kode orang tua", "protect");
            return;
        }
        HsProtect.removeAdmin(c);
        GuardCore.prefs(c).edit().clear().apply();
        GuardCore.clearStatus(getContext());
        call.resolve();
    }

    @PluginMethod
    public void syncNow(PluginCall call) {
        GuardCore.syncAsync(getContext());
        call.resolve();
    }

    @PluginMethod
    public void openUsageAccess(PluginCall call) {
        open(new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS));
        call.resolve();
    }

    @PluginMethod
    public void openAccessibility(PluginCall call) {
        open(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS));
        call.resolve();
    }

    @PluginMethod
    public void openAppSettings(PluginCall call) {
        HsProtect.allowSettings(getContext());
        Intent i = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
        i.setData(Uri.parse("package:" + getContext().getPackageName()));
        open(i);
        call.resolve();
    }

    private void open(Intent i) {
        try {
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(i);
        } catch (Exception e) {
            Intent s = new Intent(Settings.ACTION_SETTINGS);
            s.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(s);
        }
    }

    /** Pemakaian beberapa hari terakhir di HP ini (untuk tampilan anak). */
    @PluginMethod
    public void usage(PluginCall call) {
        final int days = Math.max(1, Math.min(7, call.getInt("days", 1)));
        GuardCore.IO.execute(() -> {
            try {
                JSArray arr = new JSArray();
                for (int d = 0; d < days; d++) arr.put(GuardCore.dayUsage(getContext(), d));
                JSObject o = new JSObject();
                o.put("days", arr);
                o.put("status", GuardCore.statusLine(getContext(), GuardCore.usage(getContext(), GuardCore.startOfDay(0), System.currentTimeMillis())));
                call.resolve(o);
            } catch (Exception e) {
                call.reject(e.getMessage());
            }
        });
    }

    /** Ambil info blokir terakhir (diisi layanan saat menutup aplikasi terlarang). */
    @PluginMethod
    public void consumeBlock(PluginCall call) {
        SharedPreferences sp = GuardCore.prefs(getContext());
        String s = sp.getString("block", null);
        JSObject o = new JSObject();
        try {
            if (s != null) {
                JSONObject b = new JSONObject(s);
                if (System.currentTimeMillis() - b.optLong("ts") < 60_000L) {
                    o = JSObject.fromJSONObject(b);
                }
                sp.edit().remove("block").apply();
            }
        } catch (Exception ignored) {}
        call.resolve(o);
    }

    @PluginMethod
    public void apps(PluginCall call) {
        GuardCore.IO.execute(() -> {
            JSONArray a = GuardCore.launcherApps(getContext(), false);
            JSObject o = new JSObject();
            try { o.put("apps", new JSArray(a.toString())); } catch (Exception ignored) {}
            call.resolve(o);
        });
    }

    // ---------------- Perlindungan uninstall ----------------

    @PluginMethod
    public void protectStatus(PluginCall call) {
        Context c = getContext();
        JSObject o = new JSObject();
        o.put("admin", HsProtect.adminActive(c));
        o.put("accessibility", GuardCore.hasAccessibility(c));
        o.put("on", HsProtect.on(c));
        o.put("paired", HsProtect.paired(c));
        o.put("hasKey", GuardCore.prefs(c).getString("unlockKey", null) != null);
        o.put("unlockedUntil", HsProtect.unlockedUntil(c));
        call.resolve(o);
    }

    /** Membuka layar sistem "Aktifkan aplikasi admin perangkat" dengan penjelasan. */
    @PluginMethod
    public void requestAdmin(PluginCall call) {
        try {
            Intent i = new Intent(android.app.admin.DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN);
            i.putExtra(android.app.admin.DevicePolicyManager.EXTRA_DEVICE_ADMIN, HsProtect.admin(getContext()));
            i.putExtra(android.app.admin.DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                    "Dipasang oleh orang tua agar Home-space tidak terhapus tanpa izin. Anak tetap melihat aturan & notifikasi \"Kontrol orang tua aktif\". Bisa dimatikan orang tua kapan saja.");
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getContext().startActivity(i);
            call.resolve();
        } catch (Exception e) {
            call.reject("Tidak bisa membuka pengaturan admin perangkat");
        }
    }

    /** Buka kunci sementara (15 menit) dengan kode / QR orang tua — diverifikasi offline. */
    @PluginMethod
    public void unlockProtect(PluginCall call) {
        Context c = getContext();
        JSObject o = new JSObject();
        if (GuardCore.prefs(c).getString("unlockKey", null) == null) {
            o.put("ok", false);
            o.put("reason", "nokey");
            call.resolve(o);
            return;
        }
        String res = HsProtect.tryCode(c, call.getString("code"));
        boolean ok = "ok".equals(res);
        if (ok) HsProtect.unlockFor(c, 15, "code");
        GuardCore.syncAsync(c);
        o.put("ok", ok);
        o.put("reason", res);
        o.put("lockedUntil", GuardCore.prefs(c).getLong("unlockLockedUntil", 0));
        o.put("until", HsProtect.unlockedUntil(c));
        call.resolve(o);
    }

    @PluginMethod
    public void relockProtect(PluginCall call) {
        HsProtect.relock(getContext());
        call.resolve();
    }
}
