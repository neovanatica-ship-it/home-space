// Dijalankan di GitHub Actions setelah `npx cap add android`.
// 1) Menambah izin Android yang dibutuhkan ke AndroidManifest.xml
// 2) Jika secret DEBUG_KEYSTORE_B64 tersedia: menandatangani APK dengan keystore tetap,
//    supaya SHA-1 tidak berubah tiap build (wajib untuk Login Google / Google Drive),
//    dan APK baru bisa dipasang menimpa versi lama tanpa uninstall.
import { readFileSync, writeFileSync, existsSync, mkdirSync, copyFileSync, readdirSync } from 'node:fs';

const manifestPath = 'android/app/src/main/AndroidManifest.xml';
if (!existsSync(manifestPath)) {
  console.error('AndroidManifest.xml tidak ditemukan — jalankan `cap add android` dulu.');
  process.exit(1);
}

let xml = readFileSync(manifestPath, 'utf8');
const permissions = [
  'android.permission.INTERNET',
  'android.permission.CAMERA',
  'android.permission.ACCESS_FINE_LOCATION',
  'android.permission.ACCESS_COARSE_LOCATION',
  'android.permission.POST_NOTIFICATIONS',
  'android.permission.VIBRATE',
  'android.permission.READ_CALENDAR',
  'android.permission.WRITE_CALENDAR',
  'android.permission.ACCESS_BACKGROUND_LOCATION',
  'android.permission.PACKAGE_USAGE_STATS',
];
const lines = permissions
  .filter((p) => !xml.includes(`android:name="${p}"`))
  .map((p) => p.endsWith('PACKAGE_USAGE_STATS')
    ? `    <uses-permission android:name="${p}" tools:ignore="ProtectedPermissions" />`
    : `    <uses-permission android:name="${p}" />`)
  .join('\n');
if (lines) {
  xml = xml.replace(/(\s*)<application/, `\n${lines}\n$1<application`);
  console.log('Izin ditambahkan:\n' + lines);
}

// --- Kontrol Orang Tua (layanan aksesibilitas + plugin native) ---
if (!xml.includes('xmlns:tools=')) xml = xml.replace('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ');
if (!xml.includes('<queries>')) {
  xml = xml.replace(/(\s*)<application/, `
    <queries>
        <intent><action android:name="android.intent.action.MAIN" /><category android:name="android.intent.category.LAUNCHER" /></intent>
        <intent><action android:name="android.intent.action.MAIN" /><category android:name="android.intent.category.HOME" /></intent>
    </queries>
$1<application`);
}
if (!xml.includes('.GuardService')) {
  xml = xml.replace('</application>', `
        <service
            android:name=".GuardService"
            android:exported="false"
            android:label="Kontrol Orang Tua Home-space"
            android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">
            <intent-filter>
                <action android:name="android.accessibilityservice.AccessibilityService" />
            </intent-filter>
            <meta-data android:name="android.accessibilityservice" android:resource="@xml/hs_guard_service" />
        </service>
    </application>`);
}
// Alarm SOS: layanan push sendiri (meneruskan ke plugin + alarm SOS saat app tertutup) & tombol "Matikan alarm"
if (!xml.includes('.HsMessagingService')) {
  xml = xml.replace('</application>', `
        <service android:name="com.capacitorjs.plugins.pushnotifications.MessagingService" tools:node="remove" />
        <service android:name=".HsMessagingService" android:exported="false">
            <intent-filter>
                <action android:name="com.google.firebase.MESSAGING_EVENT" />
            </intent-filter>
        </service>
        <receiver android:name=".SosStopReceiver" android:exported="false" />
    </application>`);
}
// Perlindungan uninstall (v0.19): admin perangkat — Android menolak uninstall selama aktif.
// Diaktifkan secara terbuka dari layar "Kontrol Anak", dan bisa dimatikan orang tua.
if (!xml.includes('.HsAdminReceiver')) {
  xml = xml.replace('</application>', `
        <receiver
            android:name=".HsAdminReceiver"
            android:exported="true"
            android:label="Perlindungan Home-space"
            android:description="@string/hs_admin_desc"
            android:permission="android.permission.BIND_DEVICE_ADMIN">
            <meta-data android:name="android.app.device_admin" android:resource="@xml/hs_device_admin" />
            <intent-filter>
                <action android:name="android.app.action.DEVICE_ADMIN_ENABLED" />
            </intent-filter>
        </receiver>
    </application>`);
}
// Ikon kecil & warna untuk notifikasi push (tanpa ini Android menampilkan kotak putih)
if (!xml.includes('default_notification_icon')) {
  xml = xml.replace('</application>', `
        <meta-data android:name="com.google.firebase.messaging.default_notification_icon" android:resource="@drawable/ic_stat_icon" />
        <meta-data android:name="com.google.firebase.messaging.default_notification_color" android:resource="@color/hs_notif" />
        <meta-data android:name="com.google.firebase.messaging.default_notification_channel_id" android:value="hs_push2" />
    </application>`);
}
// Pintasan saat ikon app ditekan lama: Chat, Transaksi Baru, Agenda Baru, SOS Darurat
if (!xml.includes('android.app.shortcuts')) xml = xml.replace('</activity>', '    <meta-data android:name="android.app.shortcuts" android:resource="@xml/hs_shortcuts" />\n        </activity>');
// Keyboard: layar mengecil saat mengetik (kolom chat tidak tertutup keyboard)
if (!xml.includes('windowSoftInputMode')) xml = xml.replace('android:name=".MainActivity"', 'android:name=".MainActivity"\n            android:windowSoftInputMode="adjustResize"');
writeFileSync(manifestPath, xml);

const javaDir = 'android/app/src/main/java/id/homespace/app';
mkdirSync(javaDir, { recursive: true });
for (const f of readdirSync('native/android/java')) copyFileSync(`native/android/java/${f}`, `${javaDir}/${f}`);
mkdirSync('android/app/src/main/res/xml', { recursive: true });
for (const f of readdirSync('native/android/res/xml')) copyFileSync(`native/android/res/xml/${f}`, `android/app/src/main/res/xml/${f}`);
mkdirSync('android/app/src/main/res/drawable', { recursive: true });
for (const f of readdirSync('native/android/res/drawable')) copyFileSync(`native/android/res/drawable/${f}`, `android/app/src/main/res/drawable/${f}`);
if (existsSync('native/android/res/raw')) {
  mkdirSync('android/app/src/main/res/raw', { recursive: true });
  for (const f of readdirSync('native/android/res/raw')) copyFileSync(`native/android/res/raw/${f}`, `android/app/src/main/res/raw/${f}`);
}
const colorsPath = 'android/app/src/main/res/values/hs_colors.xml';
mkdirSync('android/app/src/main/res/values', { recursive: true });
writeFileSync(colorsPath, '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="hs_notif">#B8872A</color>\n</resources>\n');
const stringsPath = 'android/app/src/main/res/values/strings.xml';
if (existsSync(stringsPath)) {
  let st = readFileSync(stringsPath, 'utf8');
  if (!st.includes('hs_guard_desc')) {
    st = st.replace('</resources>', '    <string name="hs_guard_desc">Kontrol Orang Tua Home-space: membaca NAMA aplikasi yang sedang dibuka untuk menerapkan batas waktu layar, jam istirahat/sekolah, blokir aplikasi dan kunci HP yang diatur orang tua. Isi layar hanya dibaca di layar Pengaturan untuk mencegah Home-space dihapus/dimatikan tanpa izin orang tua. Selalu tampil notifikasi saat aktif.</string>\n</resources>');
    writeFileSync(stringsPath, st);
  }
  st = readFileSync(stringsPath, 'utf8');
  if (!st.includes('hs_admin_desc')) {
    st = st.replace('</resources>', '    <string name="hs_admin_desc">Mencegah Home-space dihapus tanpa izin orang tua. Tidak mengunci, menghapus, atau memantau isi HP.</string>\n</resources>');
    writeFileSync(stringsPath, st);
  }
  st = readFileSync(stringsPath, 'utf8');
  if (!st.includes('hs_sc_chat')) {
    st = st.replace('</resources>', '    <string name="hs_sc_chat">Chat</string>\n    <string name="hs_sc_tx">Transaksi Baru</string>\n    <string name="hs_sc_event">Agenda Baru</string>\n    <string name="hs_sc_sos">SOS Darurat</string>\n</resources>');
    writeFileSync(stringsPath, st);
  }
}
// Nomor versi APK: versionCode naik tiap build (dari nomor run GitHub), versionName = versi app
if (existsSync('android/app/build.gradle')) {
  let gv = readFileSync('android/app/build.gradle', 'utf8');
  const vc = parseInt(process.env.APP_VERSION_CODE || '', 10), vn = process.env.APP_VERSION_NAME;
  if (vc > 0) gv = gv.replace(/versionCode\s+\d+/, `versionCode ${vc}`);
  if (vn) gv = gv.replace(/versionName\s+"[^"]*"/, `versionName "${vn}"`);
  writeFileSync('android/app/build.gradle', gv);
}
// HsMessagingService butuh kelas Firebase Messaging saat kompilasi
const appGradle = 'android/app/build.gradle';
if (existsSync(appGradle)) {
  let g0 = readFileSync(appGradle, 'utf8');
  if (!g0.includes('firebase-messaging')) {
    g0 = g0.replace(/dependencies\s*\{/, (m) => m + '\n    implementation "com.google.firebase:firebase-messaging:23.3.1"');
    writeFileSync(appGradle, g0);
  }
}
console.log('Kontrol Orang Tua native terpasang.');

// --- Keystore tetap ---
const ks = (process.env.DEBUG_KEYSTORE_B64 || '').replace(/\s+/g, '');
const gradlePath = 'android/app/build.gradle';
if (ks && existsSync(gradlePath)) {
  writeFileSync('android/app/homespace.keystore', Buffer.from(ks, 'base64'));
  let g = readFileSync(gradlePath, 'utf8');
  if (!g.includes('homespace.keystore')) {
    const block = `
    signingConfigs {
        debug {
            storeFile file('homespace.keystore')
            storePassword 'android'
            keyAlias 'androiddebugkey'
            keyPassword 'android'
        }
    }`;
    g = g.replace(/android\s*\{/, (m) => m + block);
    writeFileSync(gradlePath, g);
  }
  console.log('Keystore tetap dipakai untuk menandatangani APK.');
} else {
  console.log('DEBUG_KEYSTORE_B64 kosong — APK ditandatangani keystore acak (Login Google/Drive tidak akan berfungsi).');
}
