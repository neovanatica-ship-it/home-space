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
        GuardCore.prefs(getContext()).edit().clear().apply();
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
}
