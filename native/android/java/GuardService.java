package id.homespace.app;

import android.accessibilityservice.AccessibilityService;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;

import org.json.JSONObject;

import java.util.HashMap;
import java.util.Map;

/**
 * Layanan aksesibilitas Home-space untuk Kontrol Orang Tua.
 * Membaca NAMA PAKET aplikasi yang sedang dibuka agar batas waktu, jadwal istirahat/sekolah,
 * blokir aplikasi & kunci HP bisa ditegakkan. Isi layar HANYA dibaca pada layar Pengaturan /
 * pemasang paket, untuk mendeteksi upaya menghapus atau mematikan Home-space (perlindungan uninstall).
 * Selalu menampilkan notifikasi "Kontrol orang tua aktif" sehingga anak tahu.
 */
public class GuardService extends AccessibilityService {
    static GuardService instance;

    private String fgPkg;
    private long fgSince;
    private Map<String, Long> todayCache = new HashMap<>();
    private long cacheAt = 0;
    private String lastBlockPkg;
    private long lastBlockAt = 0;
    private long lastSyncAt = 0;
    private boolean screenOn = true;
    private long lastScanAt = 0;
    private long lastProtectAt = 0;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            try { onTick(); } catch (Exception ignored) {}
            GuardCore.MAIN.postDelayed(this, screenOn ? 30_000L : 120_000L);
        }
    };

    private final BroadcastReceiver screenRx = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            String a = intent.getAction();
            if (Intent.ACTION_SCREEN_OFF.equals(a)) {
                screenOn = false;
            } else if (Intent.ACTION_SCREEN_ON.equals(a) || Intent.ACTION_USER_PRESENT.equals(a)) {
                screenOn = true;
                GuardCore.syncAsync(GuardService.this);
                recheck();
            }
        }
    };

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        instance = this;
        IntentFilter f = new IntentFilter();
        f.addAction(Intent.ACTION_SCREEN_ON);
        f.addAction(Intent.ACTION_SCREEN_OFF);
        f.addAction(Intent.ACTION_USER_PRESENT);
        try { registerReceiver(screenRx, f); } catch (Exception ignored) {}
        GuardCore.MAIN.removeCallbacks(tick);
        GuardCore.MAIN.post(tick);
        GuardCore.syncAsync(this);
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        if (event == null) return;
        int type = event.getEventType();
        CharSequence p = event.getPackageName();
        if (p == null) return;
        String pkg = p.toString();
        if (HsProtect.sensitive(pkg) && protectScan(pkg, type)) return;
        if (type != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return;
        if (pkg.equals("com.android.systemui")) return;
        if (!pkg.equals(fgPkg)) {
            fgPkg = pkg;
            fgSince = System.currentTimeMillis();
        }
        check(pkg);
    }

    @Override
    public void onInterrupt() {}

    @Override
    public void onDestroy() {
        instance = null;
        GuardCore.MAIN.removeCallbacks(tick);
        try { unregisterReceiver(screenRx); } catch (Exception ignored) {}
        GuardCore.clearStatus(this);
        super.onDestroy();
    }

    private Map<String, Long> today() {
        long now = System.currentTimeMillis();
        if (now - cacheAt > 25_000L) {
            todayCache = GuardCore.usage(this, GuardCore.startOfDay(0), now);
            cacheAt = now;
        }
        return todayCache;
    }

    void recheck() {
        cacheAt = 0;
        if (fgPkg != null) check(fgPkg);
        GuardCore.showStatus(this, GuardCore.statusLine(this, today()));
    }

    private void onTick() {
        long now = System.currentTimeMillis();
        if (now - lastSyncAt > (screenOn ? 45_000L : 180_000L)) {
            lastSyncAt = now;
            GuardCore.syncAsync(this);
        }
        if (!screenOn) return;
        Map<String, Long> t = today();
        if (fgPkg != null) check(fgPkg);
        GuardCore.showStatus(this, GuardCore.statusLine(this, t));
    }

    /** Perlindungan uninstall: true bila layar ditutup. */
    private boolean protectScan(String pkg, int type) {
        long now = System.currentTimeMillis();
        if (type == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED && now - lastScanAt < 400) return false;
        lastScanAt = now;
        if (!HsProtect.on(this)) return false;
        boolean hit;
        try {
            AccessibilityNodeInfo root = getRootInActiveWindow();
            hit = HsProtect.screenTargetsUs(this, root, pkg);
        } catch (Exception e) { hit = false; }
        if (!hit) return false;
        if (now - lastProtectAt < 1200) return true;
        lastProtectAt = now;
        performGlobalAction(GLOBAL_ACTION_BACK);
        performGlobalAction(GLOBAL_ACTION_HOME);
        HsProtect.event(this, "uninstall_attempt", GuardCore.label(this, pkg));
        GuardCore.syncAsync(this);
        showBlock(new String[]{"protect", "Perlu izin orang tua",
            "Menghapus, menghentikan, atau mematikan Home-space di HP ini memerlukan kode atau QR dari orang tua. Orang tua sudah diberi tahu."}, pkg);
        return true;
    }

    private void showBlock(String[] block, String pkg) {
        long now = System.currentTimeMillis();
        try {
            JSONObject b = new JSONObject();
            b.put("code", block[0]);
            b.put("title", block[1]);
            b.put("message", block[2]);
            b.put("pkg", pkg);
            b.put("label", GuardCore.label(this, pkg));
            b.put("ts", now);
            GuardCore.prefs(this).edit().putString("block", b.toString()).apply();
        } catch (Exception ignored) {}
        performGlobalAction(GLOBAL_ACTION_HOME);
        try {
            Intent i = getPackageManager().getLaunchIntentForPackage(getPackageName());
            if (i != null) {
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT);
                i.putExtra("hs_block", true);
                startActivity(i);
            }
        } catch (Exception ignored) {}
    }

    private void check(String pkg) {
        String[] block = GuardCore.evaluate(this, pkg, today());
        if (block == null) {
            GuardCore.warnIfNeeded(this, pkg, today());
            return;
        }
        long now = System.currentTimeMillis();
        if (pkg.equals(lastBlockPkg) && now - lastBlockAt < 1500) return;
        lastBlockPkg = pkg;
        lastBlockAt = now;
        showBlock(block, pkg);
    }
}
