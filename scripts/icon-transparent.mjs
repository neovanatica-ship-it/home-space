// Dijalankan setelah `@capacitor/assets generate`: memastikan latar ikon adaptif
// benar-benar transparan, sehingga logo keluarga tampil penuh tanpa kotak/lingkaran warna.
import { readFileSync, writeFileSync, existsSync, readdirSync } from 'node:fs';

const res = 'android/app/src/main/res';
let changed = 0;
const dir = `${res}/mipmap-anydpi-v26`;
if (existsSync(dir)) {
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.xml'))) {
    const p = `${dir}/${f}`;
    let x = readFileSync(p, 'utf8');
    const y = x
      .replace(/<background\s+android:drawable="[^"]*"\s*\/>/, '<background android:drawable="@android:color/transparent" />')
      .replace(/<background>[\s\S]*?<\/background>/, '<background android:drawable="@android:color/transparent" />');
    if (y !== x) { writeFileSync(p, y); changed++; }
  }
}
const colors = `${res}/values/ic_launcher_background.xml`;
if (existsSync(colors)) {
  writeFileSync(colors, readFileSync(colors, 'utf8').replace(/(<color name="ic_launcher_background">)[^<]*(<\/color>)/, '$1#00000000$2'));
  changed++;
}
console.log(`Ikon transparan: ${changed} berkas diperbarui.`);
