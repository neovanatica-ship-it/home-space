package id.homespace.app;

import android.accessibilityservice.AccessibilityService;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.view.accessibility.AccessibilityEvent;

import org.json.JSONObject;

import java.util.HashMap;
import java.util.Map;

/**
 * Layanan aksesibilitas Home-space untuk Kontrol Orang Tua.
 * Hanya membaca NAMA PAKET aplikasi yang sedang dibuka (tidak membaca isi layar)
 * agar batas waktu, jadwal istirahat/sekolah, blokir aplikasi & kunci HP bisa ditegakkan.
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
        if (event == null || event.getEventType() != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return;
        CharSequence p = event.getPackageName();
        if (p == null) return;
        String pkg = p.toString();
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
}
