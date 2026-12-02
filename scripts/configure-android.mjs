// Menambahkan izin Android yang dibutuhkan ke AndroidManifest.xml
// setelah `npx cap add android`. Dipanggil di GitHub Actions.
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
];

const lines = permissions
  .filter((p) => !xml.includes(`android:name="${p}"`))
  .map((p) => `    <uses-permission android:name="${p}" />`)
  .join('\n');

if (lines) {
  // Sisipkan tepat sebelum tag <application ...>
  xml = xml.replace(/(\s*)<application/, `\n${lines}\n$1<application`);
  writeFileSync(manifestPath, xml);
  console.log('Izin ditambahkan:\n' + lines);
} else {
  console.log('Semua izin sudah ada.');
}
