// Dijalankan di GitHub Actions setelah `npx cap add android`.
// 1) Menambah izin Android yang dibutuhkan ke AndroidManifest.xml
// 2) Jika secret DEBUG_KEYSTORE_B64 tersedia: menandatangani APK dengan keystore tetap,
//    supaya SHA-1 tidak berubah tiap build (wajib untuk Login Google / Google Drive),
//    dan APK baru bisa dipasang menimpa versi lama tanpa uninstall.
import { readFileSync, writeFileSync, existsSync } from 'node:fs';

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
];
const lines = permissions
  .filter((p) => !xml.includes(`android:name="${p}"`))
  .map((p) => `    <uses-permission android:name="${p}" />`)
  .join('\n');
if (lines) {
  xml = xml.replace(/(\s*)<application/, `\n${lines}\n$1<application`);
  writeFileSync(manifestPath, xml);
  console.log('Izin ditambahkan:\n' + lines);
}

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
