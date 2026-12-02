# 🏠 Home-space

Aplikasi PWA manajemen rumah tangga keluarga (gabungan konsep **ADARI** + **Google Family Link**), dibungkus jadi **APK Android** menggunakan **Capacitor**, dengan backend **Supabase**. Dikompilasi gratis lewat **GitHub Actions** (tanpa Android Studio).

**Prinsip:** semua pengawasan anak bersifat **transparan** — anak selalu tahu dan menyetujui. Tidak ada akses kamera diam-diam.

---

## Modul

Keuangan · Aset & Investasi · Kalender keluarga · Ruang Anak & Uang Saku · Goals & Liburan · Rencana Makan & Belanja · Chat keluarga (+ pengumuman/alert) · Berkas & Brankas (ke Google Drive) · Check-in kamera (terlihat) · Pengawasan (jadwal belajar/tidur + lokasi) · Pengaturan & anggota.

> Dikecualikan sesuai permintaan: **Tugas & Papan Prestasi** dan **Ahli Waris**.

---

## Struktur repo

```
home-space/
├─ www/                     # Aplikasi web (file tunggal, gaya biasa)
│  ├─ index.html            # Seluruh app ada di sini
│  ├─ config.example.js     # Template konfigurasi (SALIN jadi config.js)
│  ├─ manifest.webmanifest
│  └─ icons/
├─ supabase/schema.sql      # Skema database + RLS
├─ scripts/configure-android.mjs
├─ .github/workflows/build-apk.yml   # CI build APK
├─ capacitor.config.json
└─ package.json
```

`android/` **tidak** di-commit — dibuat ulang otomatis di CI oleh `cap add android`.

---

## Setup — sekali di awal

### 1) Supabase
1. Buat project di [supabase.com](https://supabase.com).
2. Buka **SQL Editor** → tempel isi `supabase/schema.sql` → **Run**.
3. Buka **Storage** → **New bucket** → nama `media` → centang **Public bucket** (untuk foto check-in). *Atau* buat privat lalu nanti kita ganti ke signed URL.
4. Buka **Project Settings → API**, catat **Project URL** dan **anon public key**.
5. (Opsional, untuk login Google) **Authentication → Providers → Google** → aktifkan, isi Client ID/Secret dari langkah berikut. Tambahkan redirect: `id.homespace.app://auth` (untuk APK) dan URL web-mu (untuk PWA).

### 2) Google Drive (modul Berkas/Brankas)
1. [Google Cloud Console](https://console.cloud.google.com) → buat project.
2. **APIs & Services → Library** → aktifkan **Google Drive API**.
3. **Credentials → Create credentials → OAuth client ID → Web application**.
4. Di **Authorized JavaScript origins**, tambahkan origin tempat app diakses (mis. `http://localhost:8080` dan domain PWA-mu).
5. Catat **Client ID** → ini `GOOGLE_CLIENT_ID`.

> Scope yang dipakai hanya `drive.file` — app hanya bisa melihat file yang **dibuatnya sendiri**, bukan seluruh Drive. Aman.

### 3) GitHub
1. Buat repo baru (boleh **private**), mis. `home-space`.
2. Upload semua isi folder ini (drag-and-drop lewat web GitHub juga bisa).
3. **Settings → Secrets and variables → Actions → New repository secret**, tambahkan:

   | Nama secret | Isi |
   |---|---|
   | `SUPABASE_URL` | Project URL Supabase |
   | `SUPABASE_ANON_KEY` | anon public key |
   | `GOOGLE_CLIENT_ID` | OAuth Client ID (boleh kosong dulu) |
   | `DRIVE_ROOT_FOLDER_ID` | kosongkan saja |
   | `GOOGLE_SERVICES_JSON` | kosongkan dulu (lihat bagian Push) |

---

## Build APK

1. Push ke branch `main` **atau** buka tab **Actions → Build Android APK → Run workflow**.
2. Tunggu ±3–5 menit sampai hijau.
3. Buka run tersebut → bagian **Artifacts** → unduh **home-space-debug-apk**.
4. Ekstrak `.zip`, kirim `app-debug.apk` ke HP, pasang (izinkan "Install from unknown sources").

> Ini **debug APK** (untuk dites sendiri). Untuk rilis/Play Store perlu APK/AAB yang di-*sign* — bisa kita tambahkan nanti.

---

## Uji cepat di browser (tanpa build)

1. `cp www/config.example.js www/config.js` → isi `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `GOOGLE_CLIENT_ID`.
2. Jalankan server statis: `npx serve www` (atau buka via hosting-mu).
3. Daftar akun → buat rumah tangga → coba modul.

> Di browser: kamera check-in pakai kamera web, push pakai Web Notification. Plugin native penuh aktif saat jadi APK.

---

## Mengaktifkan Push FCM (pengumuman latar belakang) — menyusul

Notifikasi **saat app terbuka** sudah jalan (notifikasi lokal + realtime Supabase). Agar pengumuman penting masuk **walau app tertutup**:

1. [Firebase Console](https://console.firebase.google.com) → Add project → tambahkan app Android dengan package name **`id.homespace.app`**.
2. Unduh **`google-services.json`**.
3. Ubah ke base64: `base64 -w0 google-services.json` (Linux) → salin hasilnya.
4. Simpan sebagai GitHub secret **`GOOGLE_SERVICES_JSON`**.
5. Kirim notifikasi lewat **Edge Function** Supabase yang trigger saat ada `chat_messages` dengan `is_alert = true` → panggil FCM. (Ini langkah backend terpisah; beri tahu saya kalau mau dibuatkan.)

---

## Batasan penting (jujur di depan)

- **Fitur Family Link tingkat perangkat tidak bisa** lewat PWA-APK: batas screen-time seluruh HP, blokir instalasi aplikasi, filter konten sistem, dan pelacakan lokasi latar belakang. Itu butuh **Device Admin / Accessibility API** dan app native penuh (Google pun membatasi untuk pihak ketiga). Yang ada di Home-space adalah versi **dalam-app**: jadwal belajar/tidur, berbagi lokasi saat app dibuka, check-in kamera dengan izin.
- **Check-in kamera hanya bekerja saat app anak terbuka** dan anak menyetujui. Ini memang disengaja — tidak ada kamera diam-diam.
- Foto check-in saat ini disimpan di **Supabase Storage** (bukan Drive) agar cepat dan realtime.

---

## Catatan handoff (untuk sesi berikutnya)

Sudah selesai:
- Scaffold Capacitor + workflow GitHub Actions (build debug APK).
- Skema Supabase lengkap + RLS (dompet private, peran ortu/anak).
- `www/index.html`: auth email/password + hook Google OAuth, onboarding rumah tangga (buat/gabung via kode), 12 modul berfungsi CRUD, chat realtime + alert, check-in kamera terlihat, upload Drive (`drive.file`), lokasi & jadwal.

Belum / langkah berikut:
- Edge Function FCM untuk push alert latar belakang.
- Login Google end-to-end di APK (deep link `id.homespace.app://auth` + konfigurasi redirect Supabase).
- Auto-sign APK untuk rilis.
- Pengingat kalender otomatis (H-N) + insight finansial.
- Harga aset otomatis (emas/saham/kripto) — butuh sumber API.

---

🤖 Generated with [Claude Code](https://claude.com/claude-code)
