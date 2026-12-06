package id.homespace.app;

import android.app.admin.DevicePolicyManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.SharedPreferences;
import android.view.accessibility.AccessibilityNodeInfo;

import org.json.JSONArray;
import org.json.JSONObject;

import java.security.MessageDigest;
import java.util.Locale;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * Perlindungan agar Home-space di HP anak tidak bisa dihapus / dimatikan tanpa izin orang tua.
 * - Admin perangkat (HsAdminReceiver): Android menolak uninstall selama admin aktif.
 * - Layanan aksesibilitas (GuardService): bila layar Pengaturan / pemasang paket menampilkan
 *   Home-space bersama tombol hapus/nonaktifkan, layar ditutup & diminta kode orang tua.
 * Kode orang tua diverifikasi OFFLINE di HP: PIN tetap (sha256) atau kode 6 digit yang berganti
 * tiap 30 detik (TOTP, ditampilkan sebagai QR di HP orang tua).
 */
public class HsProtect {
    static ComponentName admin(Context c) { return new ComponentName(c, HsAdminReceiver.class); }

    static boolean adminActive(Context c) {
        try {
            DevicePolicyManager dpm = (DevicePolicyManager) c.getSystemService(Context.DEVICE_POLICY_SERVICE);
            return dpm != null && dpm.isAdminActive(admin(c));
        } catch (Exception e) { return false; }
    }

    static void removeAdmin(Context c) {
        try {
            DevicePolicyManager dpm = (DevicePolicyManager) c.getSystemService(Context.DEVICE_POLICY_SERVICE);
            if (dpm != null && dpm.isAdminActive(admin(c))) dpm.removeActiveAdmin(admin(c));
        } catch (Exception ignored) {}
    }

    static boolean paired(Context c) { return GuardCore.prefs(c).getString("secret", null) != null; }

    /** Aktif bila HP sudah terhubung sebagai HP anak, orang tua tidak mematikannya, dan tidak sedang diizinkan sementara. */
    static boolean on(Context c) {
        if (!paired(c)) return false;
        if (System.currentTimeMillis() < GuardCore.prefs(c).getLong("unprotectUntil", 0)) return false;
        JSONObject st = GuardCore.config(c).optJSONObject("settings");
        return st == null || st.optBoolean("uninstall_protect", true);
    }

    static long unlockedUntil(Context c) { return GuardCore.prefs(c).getLong("unprotectUntil", 0); }

    static void unlockFor(Context c, long minutes, String via) {
        GuardCore.prefs(c).edit().putLong("unprotectUntil", System.currentTimeMillis() + minutes * 60_000L).apply();
        event(c, "protect_unlocked", via);
    }

    static void relock(Context c) { GuardCore.prefs(c).edit().putLong("unprotectUntil", 0).apply(); }

    /** Paket yang bisa dipakai untuk menghapus / menghentikan / mematikan aplikasi. */
    static boolean sensitive(String pkg) {
        if (pkg == null) return false;
        String p = pkg.toLowerCase(Locale.ROOT);
        return p.contains("packageinstaller") || p.equals("com.android.settings") || p.contains(".settings")
            || p.contains("securitycenter") || p.contains("safecenter") || p.contains("permissionmanager")
            || p.contains("appmanager") || p.equals("com.iqoo.secure") || p.contains("devicecare") || p.contains("lool");
    }

    /** Kata yang selalu diblokir, juga saat izin sementara membuka pengaturan (mematikan perlindungan itu sendiri). */
    static final String[] HARD_WORDS = {
        "deactivate", "nonaktifkan", "device admin", "admin perangkat", "aplikasi admin",
        "use kontrol orang tua", "gunakan kontrol orang tua", "kontrol orang tua home-space"
    };

    /** Saat app sendiri membuka Info Aplikasi / izin (mis. lokasi "sepanjang waktu"), beri jeda 90 detik. */
    static void allowSettings(Context c) {
        GuardCore.prefs(c).edit().putLong("settingsAllowUntil", System.currentTimeMillis() + 90_000L).apply();
    }

    static final String[] ACTION_WORDS = {
        "uninstall", "copot", "hapus instal", "hapus pemasangan", "hapus aplikasi", "force stop", "paksa berhenti", "paksa henti",
        "deactivate", "nonaktifkan", "disable", "matikan", "turn off", "use home-space", "gunakan home-space", "clear data",
        "hapus data", "clear storage", "hapus penyimpanan", "device admin", "admin perangkat", "aplikasi admin",
        "use kontrol orang tua", "gunakan kontrol orang tua", "kontrol orang tua home-space"
    };

    /** true bila layar sekarang menampilkan Home-space bersama kata kunci aksi berbahaya. */
    static boolean screenTargetsUs(Context c, AccessibilityNodeInfo root, String pkg) {
        if (root == null) return false;
        String label = GuardCore.label(c, c.getPackageName()).toLowerCase(Locale.ROOT);
        StringBuilder sb = new StringBuilder();
        collect(root, sb, new int[]{0});
        String t = sb.toString().toLowerCase(Locale.ROOT);
        if (!(t.contains(label) || t.contains("home-space") || t.contains("home space"))) return false;
        boolean admin = adminActive(c);
        // Layar sistem "Aktifkan aplikasi admin perangkat?" saat penyiapan: jangan ditutup
        if (!admin && (t.contains("activate") || t.contains("aktifkan")) && t.contains("admin")
                && !t.contains("deactivate") && !t.contains("nonaktifkan")) return false;
        boolean installer = pkg != null && pkg.toLowerCase(Locale.ROOT).contains("packageinstaller");
        boolean allowed = !installer && System.currentTimeMillis() < GuardCore.prefs(c).getLong("settingsAllowUntil", 0);
        for (String w : allowed ? HARD_WORDS : ACTION_WORDS) if (t.contains(w)) return true;
        return false;
    }

    private static void collect(AccessibilityNodeInfo n, StringBuilder sb, int[] count) {
        if (n == null || count[0] > 600 || sb.length() > 6000) return;
        count[0]++;
        CharSequence t = n.getText(), d = n.getContentDescription();
        if (t != null) sb.append(t).append(' ');
        if (d != null) sb.append(d).append(' ');
        for (int i = 0; i < n.getChildCount(); i++) {
            AccessibilityNodeInfo ch = n.getChild(i);
            collect(ch, sb, count);
        }
    }

    /** Verifikasi kode orang tua: PIN tetap atau kode 6 digit (berlaku ±2 menit). */
    static boolean verify(Context c, String code) {
        if (code == null) return false;
        String v = code.trim().replaceAll("(?i)^hsu1:", "").replaceAll("[^0-9]", "");
        if (v.length() < 4) return false;
        SharedPreferences sp = GuardCore.prefs(c);
        String key = sp.getString("unlockKey", null), pinSha = sp.getString("unlockPin", null);
        if (key == null) return false;
        try {
            if (pinSha != null && pinSha.equalsIgnoreCase(sha256Hex(key + ":" + v))) return true;
            if (v.length() == 6) {
                long step = System.currentTimeMillis() / 1000L / 30L;
                for (long d = -4; d <= 2; d++) if (v.equals(totp(key, step + d))) return true;
            }
        } catch (Exception ignored) {}
        return false;
    }

    /** Verifikasi dengan pembatasan percobaan: 5× salah → terkunci 10 menit. Hasil: ok / bad / locked. */
    static String tryCode(Context c, String code) {
        SharedPreferences sp = GuardCore.prefs(c);
        long now = System.currentTimeMillis();
        if (now < sp.getLong("unlockLockedUntil", 0)) return "locked";
        if (verify(c, code)) {
            sp.edit().putInt("unlockFails", 0).putLong("unlockLockedUntil", 0).apply();
            return "ok";
        }
        int f = sp.getInt("unlockFails", 0) + 1;
        SharedPreferences.Editor ed = sp.edit().putInt("unlockFails", f);
        if (f >= 5) ed.putInt("unlockFails", 0).putLong("unlockLockedUntil", now + 10 * 60_000L);
        ed.apply();
        event(c, "unlock_failed", "");
        return f >= 5 ? "locked" : "bad";
    }

    static String sha256Hex(String s) throws Exception {
        byte[] h = MessageDigest.getInstance("SHA-256").digest(s.getBytes("UTF-8"));
        StringBuilder sb = new StringBuilder();
        for (byte b : h) sb.append(String.format(Locale.ROOT, "%02x", b & 0xff));
        return sb.toString();
    }

    static byte[] hex(String s) {
        int n = s.length() / 2;
        byte[] out = new byte[n];
        for (int i = 0; i < n; i++) out[i] = (byte) Integer.parseInt(s.substring(i * 2, i * 2 + 2), 16);
        return out;
    }

    /** RFC 6238 (HMAC-SHA1, 6 digit, langkah 30 detik). Kunci = heks. */
    static String totp(String keyHex, long step) throws Exception {
        byte[] msg = new byte[8];
        for (int i = 7; i >= 0; i--) { msg[i] = (byte) (step & 0xff); step >>= 8; }
        Mac mac = Mac.getInstance("HmacSHA1");
        mac.init(new SecretKeySpec(hex(keyHex), "HmacSHA1"));
        byte[] h = mac.doFinal(msg);
        int o = h[h.length - 1] & 0xf;
        int bin = ((h[o] & 0x7f) << 24) | ((h[o + 1] & 0xff) << 16) | ((h[o + 2] & 0xff) << 8) | (h[o + 3] & 0xff);
        return String.format(Locale.ROOT, "%06d", bin % 1_000_000);
    }

    /** Catat kejadian untuk dikirim ke server saat sinkron berikutnya (→ notifikasi ke orang tua). */
    static void event(Context c, String kind, String info) {
        try {
            SharedPreferences sp = GuardCore.prefs(c);
            long now = System.currentTimeMillis();
            if ("uninstall_attempt".equals(kind) && now - sp.getLong("lastAttemptEv", 0) < 10 * 60_000L) return;
            if ("uninstall_attempt".equals(kind)) sp.edit().putLong("lastAttemptEv", now).apply();
            JSONArray a = new JSONArray(sp.getString("events", "[]"));
            JSONObject e = new JSONObject();
            e.put("kind", kind);
            e.put("info", info == null ? "" : info);
            e.put("t", now);
            a.put(e);
            while (a.length() > 20) a.remove(0);
            sp.edit().putString("events", a.toString()).apply();
        } catch (Exception ignored) {}
    }

    static void store(Context c, JSONObject unlock) {
        if (unlock == null) return;
        SharedPreferences.Editor ed = GuardCore.prefs(c).edit();
        String k = unlock.optString("key", ""), p = unlock.optString("pin", "");
        if (!k.isEmpty()) ed.putString("unlockKey", k);
        if (!p.isEmpty()) ed.putString("unlockPin", p); else ed.remove("unlockPin");
        ed.apply();
    }
}
