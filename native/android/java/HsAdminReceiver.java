package id.homespace.app;

import android.app.admin.DeviceAdminReceiver;
import android.content.Context;
import android.content.Intent;

/** Admin perangkat Home-space: selama aktif, aplikasi tidak bisa di-uninstall. */
public class HsAdminReceiver extends DeviceAdminReceiver {
    @Override
    public CharSequence onDisableRequested(Context context, Intent intent) {
        HsProtect.event(context, "admin_disable_requested", "");
        GuardCore.syncAsync(context);
        return "Perlindungan Home-space dipasang orang tua. Menonaktifkannya akan memberi tahu orang tua dan memerlukan kode orang tua.";
    }

    @Override
    public void onDisabled(Context context, Intent intent) {
        HsProtect.event(context, "admin_disabled", "");
        GuardCore.syncAsync(context);
    }

    @Override
    public void onEnabled(Context context, Intent intent) {
        HsProtect.event(context, "admin_enabled", "");
        GuardCore.syncAsync(context);
    }
}
