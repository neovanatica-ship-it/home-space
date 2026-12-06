package id.homespace.app;

import android.Manifest;
import android.app.AppOpsManager;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.usage.UsageEvents;
import android.app.usage.UsageStatsManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.location.Location;
import android.location.LocationManager;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.MediaPlayer;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Base64;

import androidx.core.app.NotificationCompat;
import androidx.core.content.ContextCompat;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Logika bersama Kontrol Orang Tua Home-space:
 * hitung waktu layar (UsageStatsManager), evaluasi aturan, sinkron ke Supabase
 * (RPC device_sync dengan device secret), notifikasi status yang selalu terlihat.
 * Semua kontrol bersifat TERBUKA: anak melihat notifikasi "Kontrol orang tua aktif".
 */
public class GuardCore {
    static final String PREFS = "hs_guard";
    static final String CHANNEL = "hs_guard";
    static final int NOTIF_ID = 7301;
    static final ExecutorService IO = Executors.newSingleThreadExecutor();
    static final Handler MAIN = new Handler(Looper.getMainLooper());

    static SharedPreferences prefs(Context c) {
        return c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    // ---------------- Izin ----------------
    static boolean hasUsageAccess(Context c) {
        try {
            AppOpsManager ops = (AppOpsManager) c.getSystemService(Context.APP_OPS_SERVICE);
            int mode;
            if (Build.VERSION.SDK_INT >= 29) {
                mode = ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), c.getPackageName());
            } else {
                mode = ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), c.getPackageName());
            }
            return mode == AppOpsManager.MODE_ALLOWED;
        } catch (Exception e) {
            return false;
        }
    }

    static boolean hasAccessibility(Context c) {
        String s = Settings.Secure.getString(c.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
        if (s == null) return false;
        String me = new ComponentName(c, GuardService.class).flattenToString().toLowerCase(Locale.ROOT);
        String meShort = new ComponentName(c, GuardService.class).flattenToShortString().toLowerCase(Locale.ROOT);
        String low = s.toLowerCase(Locale.ROOT);
        return low.contains(me) || low.contains(meShort);
    }

    static boolean hasPerm(Context c, String p) {
        return ContextCompat.checkSelfPermission(c, p) == PackageManager.PERMISSION_GRANTED;
    }

    static JSONObject perms(Context c) {
        JSONObject o = new JSONObject();
        try {
            o.put("usage", hasUsageAccess(c));
            o.put("accessibility", hasAccessibility(c));
            o.put("location", hasPerm(c, Manifest.permission.ACCESS_FINE_LOCATION) || hasPerm(c, Manifest.permission.ACCESS_COARSE_LOCATION));
            o.put("bgLocation", Build.VERSION.SDK_INT < 29 || hasPerm(c, Manifest.permission.ACCESS_BACKGROUND_LOCATION));
            o.put("notifications", Build.VERSION.SDK_INT < 33 || hasPerm(c, Manifest.permission.POST_NOTIFICATIONS));
            o.put("admin", HsProtect.adminActive(c));
        } catch (Exception ignored) {}
        return o;
    }

    // ---------------- Waktu ----------------
    static long startOfDay(int daysAgo) {
        Calendar cal = Calendar.getInstance();
        cal.set(Calendar.HOUR_OF_DAY, 0);
        cal.set(Calendar.MINUTE, 0);
        cal.set(Calendar.SECOND, 0);
        cal.set(Calendar.MILLISECOND, 0);
        cal.add(Calendar.DAY_OF_YEAR, -daysAgo);
        return cal.getTimeInMillis();
    }

    static String dayKey(long t) {
        return new SimpleDateFormat("yyyy-MM-dd", Locale.US).format(t);
    }

    /** Waktu pakai per paket (ms) dalam rentang [start, end). */
    static Map<String, Long> usage(Context c, long start, long end) {
        Map<String, Long> m = new HashMap<>();
        if (!hasUsageAccess(c)) return m;
        UsageStatsManager um = (UsageStatsManager) c.getSystemService(Context.USAGE_STATS_SERVICE);
        if (um == null) return m;
        UsageEvents ev = um.queryEvents(start, end);
        if (ev == null) return m;
        UsageEvents.Event e = new UsageEvents.Event();
        String cur = null;
        long curStart = 0;
        while (ev.hasNextEvent()) {
            ev.getNextEvent(e);
            int t = e.getEventType();
            String p = e.getPackageName();
            long ts = e.getTimeStamp();
            if (t == 1) { // ACTIVITY_RESUMED / MOVE_TO_FOREGROUND
                if (cur != null && !cur.equals(p)) add(m, cur, ts - curStart);
                if (cur == null || !cur.equals(p)) { cur = p; curStart = ts; }
            } else if (t == 2) { // ACTIVITY_PAUSED
                if (cur != null && cur.equals(p)) { add(m, cur, ts - curStart); cur = null; }
            } else if (t == 16 || t == 26) { // SCREEN_NON_INTERACTIVE / DEVICE_SHUTDOWN
                if (cur != null) { add(m, cur, ts - curStart); cur = null; }
            }
        }
        if (cur != null) {
            long now = Math.min(end, System.currentTimeMillis());
            if (now > curStart) add(m, cur, now - curStart);
        }
        return m;
    }

    private static void add(Map<String, Long> m, String p, long d) {
        if (p == null || d <= 0) return;
        Long v = m.get(p);
        m.put(p, (v == null ? 0L : v) + d);
    }

    static Set<String> homeCache;
    static String imeCache = "";
    static long homeAt = 0;

    static Set<String> homePackages(Context c) {
        long now = System.currentTimeMillis();
        if (homeCache != null && now - homeAt < 60_000L) return homeCache;
        Set<String> out = new HashSet<>();
        try {
            Intent i = new Intent(Intent.ACTION_MAIN);
            i.addCategory(Intent.CATEGORY_HOME);
            for (ResolveInfo ri : c.getPackageManager().queryIntentActivities(i, 0)) {
                if (ri.activityInfo != null) out.add(ri.activityInfo.packageName);
            }
        } catch (Exception ignored) {}
        homeCache = out;
        homeAt = now;
        imeCache = readIme(c);
        return out;
    }

    static String readIme(Context c) {
        try {
            String s = Settings.Secure.getString(c.getContentResolver(), Settings.Secure.DEFAULT_INPUT_METHOD);
            if (s != null && s.contains("/")) return s.substring(0, s.indexOf('/'));
        } catch (Exception ignored) {}
        return "";
    }

    /** Paket yang tidak pernah diblokir & tidak dihitung: app ini, launcher, telepon, sistem, keyboard. */
    static boolean isExempt(Context c, String pkg) {
        if (pkg == null) return true;
        if (pkg.equals(c.getPackageName())) return true;
        if (pkg.equals("android") || pkg.equals("com.android.systemui")) return true;
        if (pkg.contains("dialer") || pkg.contains("telecom") || pkg.contains("incallui") || pkg.contains("emergency")) return true;
        if (pkg.contains("permissioncontroller") || pkg.contains("packageinstaller")) return true;
        Set<String> home = homePackages(c);
        if (pkg.equals(imeCache)) return true;
        return home.contains(pkg);
    }

    static String label(Context c, String pkg) {
        try {
            PackageManager pm = c.getPackageManager();
            ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
            return String.valueOf(pm.getApplicationLabel(ai));
        } catch (Exception e) {
            return pkg;
        }
    }

    // ---------------- Konfigurasi ----------------
    static JSONObject config(Context c) {
        try {
            String s = prefs(c).getString("config", null);
            return s == null ? null : new JSONObject(s);
        } catch (Exception e) {
            return null;
        }
    }

    static JSONObject ruleFor(JSONObject cfg, String pkg) {
        if (cfg == null) return null;
        JSONArray rules = cfg.optJSONArray("rules");
        if (rules == null) return null;
        for (int i = 0; i < rules.length(); i++) {
            JSONObject r = rules.optJSONObject(i);
            if (r != null && pkg.equals(r.optString("pkg"))) return r;
        }
        return null;
    }

    static Set<String> unlimited(JSONObject cfg) {
        Set<String> s = new HashSet<>();
        if (cfg == null) return s;
        JSONArray rules = cfg.optJSONArray("rules");
        if (rules == null) return s;
        for (int i = 0; i < rules.length(); i++) {
            JSONObject r = rules.optJSONObject(i);
            if (r != null && "unlimited".equals(r.optString("mode"))) s.add(r.optString("pkg"));
        }
        return s;
    }

    static int parseHm(String s, int def) {
        try {
            String[] p = s.split(":");
            return Integer.parseInt(p[0].trim()) * 60 + Integer.parseInt(p[1].trim().substring(0, 2));
        } catch (Exception e) {
            return def;
        }
    }

    static boolean hasDay(JSONArray days, int dow) {
        if (days == null || days.length() == 0) return true;
        for (int i = 0; i < days.length(); i++) if (days.optInt(i, -1) == dow) return true;
        return false;
    }

    /** Apakah sekarang berada di jendela jadwal (mendukung lewat tengah malam, mis. 21:00–05:00). */
    static boolean inWindow(String from, String to, JSONArray days) {
        Calendar now = Calendar.getInstance();
        int dow = now.get(Calendar.DAY_OF_WEEK) - 1; // 0 = Minggu
        int min = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE);
        int a = parseHm(from, 21 * 60), b = parseHm(to, 5 * 60);
        if (a == b) return false;
        if (a < b) return min >= a && min < b && hasDay(days, dow);
        if (min >= a && hasDay(days, dow)) return true;
        return min < b && hasDay(days, (dow + 6) % 7);
    }

    static long bonusMs(JSONObject st) {
        if (st == null) return 0;
        String bd = st.optString("bonus_date", "");
        if (!dayKey(System.currentTimeMillis()).equals(bd)) return 0;
        return st.optInt("bonus_min", 0) * 60000L;
    }

    /** Total waktu layar hari ini yang dihitung ke batas harian (tanpa app ini, launcher & app tanpa batas). */
    static long countedTotal(Context c, Map<String, Long> today, JSONObject cfg) {
        Set<String> unl = unlimited(cfg);
        long sum = 0;
        for (Map.Entry<String, Long> en : today.entrySet()) {
            String p = en.getKey();
            if (unl.contains(p) || isExempt(c, p)) continue;
            sum += en.getValue();
        }
        return sum;
    }

    /** @return null bila boleh, atau {kode, judul, pesan}. */
    static String[] evaluate(Context c, String pkg, Map<String, Long> today) {
        if (pkg == null || isExempt(c, pkg)) return null;
        JSONObject cfg = config(c);
        if (cfg == null) return null;
        JSONObject st = cfg.optJSONObject("settings");
        if (st == null) st = new JSONObject();
        JSONObject r = ruleFor(cfg, pkg);
        String mode = r == null ? "" : r.optString("mode");
        if (st.optBoolean("locked", false))
            return new String[]{"locked", "HP dikunci orang tua", "Orang tua mengunci HP ini sementara. Telepon tetap bisa dipakai."};
        if ("unlimited".equals(mode)) return null;
        if ("blocked".equals(mode))
            return new String[]{"blocked", "Aplikasi diblokir", "Aplikasi ini diblokir oleh orang tua."};
        if (st.optBoolean("downtime_on", false) && inWindow(st.optString("downtime_start", "21:00"), st.optString("downtime_end", "05:00"), st.optJSONArray("downtime_days")))
            return new String[]{"downtime", "Waktunya istirahat", "Jam istirahat " + st.optString("downtime_start") + "–" + st.optString("downtime_end") + ". Sampai besok ya!"};
        if (st.optBoolean("school_on", false) && inWindow(st.optString("school_start", "07:00"), st.optString("school_end", "13:00"), st.optJSONArray("school_days")))
            return new String[]{"school", "Waktu sekolah", "Fokus belajar dulu sampai " + st.optString("school_end") + "."};
        if (st.optBoolean("daily_limit_on", false)) {
            long lim = st.optInt("daily_limit_min", 0) * 60000L + bonusMs(st);
            if (countedTotal(c, today, cfg) >= lim)
                return new String[]{"daily", "Waktu layar hari ini habis", "Batas harian sudah tercapai. Kamu bisa minta waktu tambahan ke orang tua."};
        }
        if ("limit".equals(mode)) {
            Long u = today.get(pkg);
            if (u != null && u >= r.optInt("minutes", 60) * 60000L) {
                String msg = r.optString("warn_msg", "");
                if (msg.equals("null")) msg = "";
                return new String[]{"applimit", "Batas aplikasi tercapai", msg.isEmpty() ? "Waktu untuk aplikasi ini hari ini sudah habis." : msg};
            }
        }
        return null;
    }

    /** Ringkasan untuk notifikasi status. */
    static String statusLine(Context c, Map<String, Long> today) {
        JSONObject cfg = config(c);
        if (cfg == null) return "Menunggu pengaturan dari orang tua";
        JSONObject st = cfg.optJSONObject("settings");
        if (st == null) st = new JSONObject();
        if (st.optBoolean("locked", false)) return "HP dikunci orang tua";
        if (st.optBoolean("downtime_on", false) && inWindow(st.optString("downtime_start"), st.optString("downtime_end"), st.optJSONArray("downtime_days")))
            return "Waktu istirahat sampai " + st.optString("downtime_end");
        if (st.optBoolean("school_on", false) && inWindow(st.optString("school_start"), st.optString("school_end"), st.optJSONArray("school_days")))
            return "Waktu sekolah sampai " + st.optString("school_end");
        long used = countedTotal(c, today, cfg);
        if (st.optBoolean("daily_limit_on", false)) {
            long left = st.optInt("daily_limit_min", 0) * 60000L + bonusMs(st) - used;
            return left <= 0 ? "Waktu layar hari ini habis" : "Sisa waktu layar " + fmt(left);
        }
        return "Waktu layar hari ini " + fmt(used);
    }

    static String fmt(long ms) {
        long m = Math.max(0, ms / 60000L);
        return m >= 60 ? (m / 60) + " j " + (m % 60) + " mnt" : m + " mnt";
    }

    // ---------------- Notifikasi status (selalu terlihat) ----------------
    static void showStatus(Context c, String text) {
        try {
            NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CHANNEL) == null) {
                NotificationChannel ch = new NotificationChannel(CHANNEL, "Kontrol orang tua", NotificationManager.IMPORTANCE_LOW);
                ch.setDescription("Status kontrol orang tua Home-space");
                ch.setShowBadge(false);
                nm.createNotificationChannel(ch);
            }
            Intent open = c.getPackageManager().getLaunchIntentForPackage(c.getPackageName());
            PendingIntent pi = open == null ? null : PendingIntent.getActivity(c, 0, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
            NotificationCompat.Builder b = new NotificationCompat.Builder(c, CHANNEL)
                    .setSmallIcon(android.R.drawable.ic_lock_idle_lock)
                    .setContentTitle("Kontrol orang tua aktif")
                    .setContentText(text)
                    .setOngoing(true)
                    .setOnlyAlertOnce(true)
                    .setPriority(NotificationCompat.PRIORITY_LOW);
            if (pi != null) b.setContentIntent(pi);
            nm.notify(NOTIF_ID, b.build());
        } catch (Exception ignored) {}
    }

    /** Peringatan custom orang tua sebelum batas aplikasi habis (sekali per aplikasi per hari). */
    static void warnIfNeeded(Context c, String pkg, Map<String, Long> today) {
        try {
            if (pkg == null || isExempt(c, pkg)) return;
            JSONObject r = ruleFor(config(c), pkg);
            if (r == null || !"limit".equals(r.optString("mode"))) return;
            int warn = r.optInt("warn_min", 0);
            if (warn <= 0) return;
            Long u = today.get(pkg);
            long used = u == null ? 0 : u, lim = r.optInt("minutes", 60) * 60000L;
            if (used < lim - warn * 60000L || used >= lim) return;
            String key = "warned_" + dayKey(System.currentTimeMillis()) + "_" + pkg;
            SharedPreferences sp = prefs(c);
            if (sp.getBoolean(key, false)) return;
            sp.edit().putBoolean(key, true).apply();
            long left = Math.max(1, (lim - used + 59_999L) / 60000L);
            String msg = r.optString("warn_msg", "");
            if (msg.equals("null") || msg.isEmpty()) msg = "Waktu untuk aplikasi ini hampir habis. Simpan dulu ya!";
            NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel("hs_warn") == null) {
                NotificationChannel ch = new NotificationChannel("hs_warn", "Peringatan batas aplikasi", NotificationManager.IMPORTANCE_HIGH);
                ch.setDescription("Pesan dari orang tua sebelum waktu aplikasi habis");
                nm.createNotificationChannel(ch);
            }
            NotificationCompat.Builder b = new NotificationCompat.Builder(c, "hs_warn")
                    .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                    .setContentTitle("⏳ Sisa " + left + " menit · " + label(c, pkg))
                    .setContentText(msg)
                    .setStyle(new NotificationCompat.BigTextStyle().bigText(msg))
                    .setAutoCancel(true)
                    .setPriority(NotificationCompat.PRIORITY_HIGH);
            nm.notify(7400 + (pkg.hashCode() & 0xff), b.build());
        } catch (Exception ignored) {}
    }

    static void clearStatus(Context c) {
        try {
            NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm != null) nm.cancel(NOTIF_ID);
        } catch (Exception ignored) {}
    }

    // ---------------- Bunyikan HP (perintah orang tua) ----------------
    static MediaPlayer player;

    static void ring(Context c) {
        MAIN.post(() -> {
            try {
                if (player != null) { player.release(); player = null; }
                AudioManager am = (AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
                if (am != null) am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0);
                Uri u = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM);
                if (u == null) u = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE);
                MediaPlayer mp = new MediaPlayer();
                mp.setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
                mp.setDataSource(c, u);
                mp.setLooping(true);
                mp.prepare();
                mp.start();
                player = mp;
                showStatus(c, "Orang tua sedang membunyikan HP ini");
                MAIN.postDelayed(() -> {
                    try { if (player != null) { player.stop(); player.release(); player = null; } } catch (Exception ignored) {}
                }, 25000);
            } catch (Exception ignored) {}
        });
    }

    // ---------------- Daftar aplikasi ----------------
    static JSONArray launcherApps(Context c, boolean withIcons) {
        JSONArray arr = new JSONArray();
        try {
            PackageManager pm = c.getPackageManager();
            Intent i = new Intent(Intent.ACTION_MAIN);
            i.addCategory(Intent.CATEGORY_LAUNCHER);
            List<ResolveInfo> list = pm.queryIntentActivities(i, 0);
            Set<String> seen = new HashSet<>();
            for (ResolveInfo ri : list) {
                String p = ri.activityInfo.packageName;
                if (p.equals(c.getPackageName()) || !seen.add(p)) continue;
                JSONObject o = new JSONObject();
                o.put("pkg", p);
                o.put("label", String.valueOf(ri.loadLabel(pm)));
                if (withIcons) o.put("icon", iconData(ri.loadIcon(pm)));
                arr.put(o);
            }
        } catch (Exception ignored) {}
        return arr;
    }

    static String iconData(Drawable d) {
        try {
            int s = 96;
            Bitmap bm = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
            Canvas cv = new Canvas(bm);
            d.setBounds(0, 0, s, s);
            d.draw(cv);
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            bm.compress(Bitmap.CompressFormat.PNG, 100, bo);
            return "data:image/png;base64," + Base64.encodeToString(bo.toByteArray(), Base64.NO_WRAP);
        } catch (Exception e) {
            return null;
        }
    }

    // ---------------- Pemakaian untuk dikirim ----------------
    static JSONObject dayUsage(Context c, int daysAgo) throws Exception {
        long s = startOfDay(daysAgo), e = daysAgo == 0 ? System.currentTimeMillis() : startOfDay(daysAgo - 1);
        Map<String, Long> m = usage(c, s, e);
        JSONObject cfg = config(c);
        long total = countedTotal(c, m, cfg);
        List<Map.Entry<String, Long>> es = new ArrayList<>(m.entrySet());
        Collections.sort(es, (a, b) -> Long.compare(b.getValue(), a.getValue()));
        JSONArray apps = new JSONArray();
        int n = 0;
        for (Map.Entry<String, Long> en : es) {
            if (isExempt(c, en.getKey())) continue;
            long mins = Math.round(en.getValue() / 60000.0);
            if (mins < 1 && n >= 8) continue;
            JSONObject a = new JSONObject();
            a.put("pkg", en.getKey());
            a.put("label", label(c, en.getKey()));
            a.put("min", mins);
            apps.put(a);
            if (++n >= 40) break;
        }
        JSONObject o = new JSONObject();
        o.put("day", dayKey(s));
        o.put("total_min", Math.round(total / 60000.0));
        o.put("apps", apps);
        return o;
    }

    static JSONObject battery(Context c) {
        JSONObject o = new JSONObject();
        try {
            Intent b = c.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            if (b != null) {
                int lvl = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1), sc = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
                int stt = b.getIntExtra(BatteryManager.EXTRA_STATUS, -1);
                o.put("battery", lvl < 0 ? JSONObject.NULL : Math.round(lvl * 100f / sc));
                o.put("charging", stt == BatteryManager.BATTERY_STATUS_CHARGING || stt == BatteryManager.BATTERY_STATUS_FULL);
            }
        } catch (Exception ignored) {}
        return o;
    }

    // ---------------- Lokasi (untuk Tempat Keluarga) ----------------
    static volatile Location lastLoc;

    static void refreshLocation(Context c) {
        try {
            if (!(hasPerm(c, Manifest.permission.ACCESS_FINE_LOCATION) || hasPerm(c, Manifest.permission.ACCESS_COARSE_LOCATION))) return;
            LocationManager lm = (LocationManager) c.getSystemService(Context.LOCATION_SERVICE);
            if (lm == null) return;
            for (String p : new String[]{LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER}) {
                try {
                    Location l = lm.getLastKnownLocation(p);
                    if (l != null && (lastLoc == null || l.getTime() > lastLoc.getTime())) lastLoc = l;
                } catch (SecurityException ignored) {}
            }
            if (Build.VERSION.SDK_INT >= 30 && lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                lm.getCurrentLocation(LocationManager.NETWORK_PROVIDER, null, c.getMainExecutor(), l -> {
                    if (l != null) lastLoc = l;
                });
            }
        } catch (Exception ignored) {}
    }

    // ---------------- Sinkron ke Supabase ----------------
    static volatile boolean syncing = false;

    static void syncAsync(Context ctx) {
        final Context c = ctx.getApplicationContext();
        if (syncing) return;
        syncing = true;
        IO.execute(() -> {
            try { syncNow(c); } catch (Exception ignored) {} finally { syncing = false; }
        });
    }

    static void syncNow(Context c) throws Exception {
        SharedPreferences sp = prefs(c);
        String url = sp.getString("url", null), anon = sp.getString("anon", null), dev = sp.getString("device", null), sec = sp.getString("secret", null);
        if (url == null || anon == null || dev == null || sec == null) return;
        long now = System.currentTimeMillis();

        JSONObject status = battery(c);
        status.put("perms", perms(c));
        status.put("model", Build.MANUFACTURER + " " + Build.MODEL);
        status.put("android", Build.VERSION.RELEASE);
        status.put("app_version", sp.getString("appVersion", ""));
        JSONArray events = new JSONArray(sp.getString("events", "[]"));
        final int sentEvents = events.length();
        status.put("events", events);
        status.put("protect_until", HsProtect.unlockedUntil(c));

        JSONArray usageArr = new JSONArray();
        if (hasUsageAccess(c)) {
            usageArr.put(dayUsage(c, 0));
            if (now - sp.getLong("histAt", 0) > 3 * 3600_000L) {
                for (int d = 1; d <= 6; d++) usageArr.put(dayUsage(c, d));
                sp.edit().putLong("histAt", now).apply();
            }
        }

        Object apps = JSONObject.NULL;
        if (sp.getBoolean("needApps", true) || now - sp.getLong("appsAt", 0) > 12 * 3600_000L) {
            apps = launcherApps(c, true);
        }

        Object loc = JSONObject.NULL;
        if (now - sp.getLong("locAt", 0) > 4 * 60_000L) {
            refreshLocation(c);
            Location l = lastLoc;
            if (l != null && now - l.getTime() < 30 * 60_000L) {
                JSONObject lo = new JSONObject();
                lo.put("lat", l.getLatitude());
                lo.put("lng", l.getLongitude());
                lo.put("acc", l.getAccuracy());
                loc = lo;
                sp.edit().putLong("locAt", now).apply();
            }
        }

        JSONObject body = new JSONObject();
        body.put("p_device", dev);
        body.put("p_secret", sec);
        body.put("p_status", status);
        body.put("p_usage", usageArr);
        body.put("p_apps", apps);
        body.put("p_loc", loc);

        String res = post(url + "/rest/v1/rpc/device_sync", anon, body.toString());
        if (res == null) return;
        JSONObject r = new JSONObject(res);
        if (r.has("error")) {
            if ("unpaired".equals(r.optString("error"))) { sp.edit().remove("secret").apply(); HsProtect.removeAdmin(c); }
            return;
        }
        if (apps != JSONObject.NULL) sp.edit().putBoolean("needApps", false).putLong("appsAt", now).apply();
        JSONObject cfg = new JSONObject();
        cfg.put("settings", r.optJSONObject("settings"));
        cfg.put("rules", r.optJSONArray("rules"));
        sp.edit().putString("config", cfg.toString()).putLong("syncAt", now).apply();
        HsProtect.store(c, r.optJSONObject("unlock"));
        if (sentEvents > 0) {
            try {
                JSONArray cur = new JSONArray(sp.getString("events", "[]")), rest = new JSONArray();
                for (int i = sentEvents; i < cur.length(); i++) rest.put(cur.get(i));
                sp.edit().putString("events", rest.toString()).apply();
            } catch (Exception ignored) {}
        }
        JSONArray cmds = r.optJSONArray("commands");
        if (cmds != null) {
            for (int i = 0; i < cmds.length(); i++) {
                JSONObject cmd = cmds.optJSONObject(i);
                if (cmd == null) continue;
                String k = cmd.optString("kind");
                if ("sound".equals(k)) ring(c);
                else if ("apps".equals(k)) sp.edit().putBoolean("needApps", true).apply();
                else if ("unprotect".equals(k)) HsProtect.unlockFor(c, 15, "parent_remote");
            }
        }
        if (GuardService.instance != null) MAIN.post(() -> { if (GuardService.instance != null) GuardService.instance.recheck(); });
    }

    static String post(String u, String anon, String json) {
        HttpURLConnection con = null;
        try {
            con = (HttpURLConnection) new URL(u).openConnection();
            con.setConnectTimeout(15000);
            con.setReadTimeout(20000);
            con.setRequestMethod("POST");
            con.setDoOutput(true);
            con.setRequestProperty("Content-Type", "application/json");
            con.setRequestProperty("apikey", anon);
            con.setRequestProperty("Authorization", "Bearer " + anon);
            try (OutputStream os = con.getOutputStream()) { os.write(json.getBytes(StandardCharsets.UTF_8)); }
            int code = con.getResponseCode();
            InputStream is = code >= 400 ? con.getErrorStream() : con.getInputStream();
            if (is == null) return null;
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = is.read(buf)) > 0) bo.write(buf, 0, n);
            is.close();
            return code >= 400 ? null : bo.toString("UTF-8");
        } catch (Exception e) {
            return null;
        } finally {
            if (con != null) con.disconnect();
        }
    }
}
