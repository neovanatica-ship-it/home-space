# Panduan Push Notification (v0.12)

Dengan push notification, notifikasi tetap muncul di HP walaupun aplikasi Home-space sedang ditutup. Ini berlaku untuk chat baru, pengumuman, SOS, pemberitahuan dari orang tua, permintaan check-in, permintaan waktu layar, dan notifikasi tiba/pergi.

Tanpa langkah di bawah, aplikasi tetap jalan. Notifikasi hanya muncul ketika app sedang terbuka atau masih berjalan di latar.

Cara kerjanya: ada baris baru di database, lalu trigger `push_dispatch` (pg_net) memanggil Edge Function `send-push`. Function itu meneruskan pesan ke Firebase Cloud Messaging, dan Firebase mengirimkannya ke HP anggota keluarga.

---

## 1. Jalankan migrasi database
Buka Supabase → **SQL Editor**, tempel seluruh isi `supabase/migrasi-v0.12.sql`, lalu klik **Run**.
Migrasi ini juga mengaktifkan ekstensi `pg_net`. Kalau muncul error soal pg_net, aktifkan dulu lewat **Database → Extensions → pg_net**, lalu jalankan ulang migrasinya.

## 2. Buat project Firebase
1. Buka https://console.firebase.google.com → **Add project**. Google Analytics boleh dimatikan.
2. Di halaman project, klik **Add app**, pilih ikon **Android**.
3. Isi **Android package name** dengan `id.homespace.app` (harus persis sama), lalu klik **Register app**.
4. Unduh file **google-services.json**. Langkah SDK berikutnya bisa dilewati dengan klik *Next* sampai selesai.

## 3. Masukkan google-services.json ke GitHub
File ini harus diubah ke base64 dulu:
- **Windows (PowerShell):** `[Convert]::ToBase64String([IO.File]::ReadAllBytes("google-services.json")) | Set-Clipboard`
- **Mac/Linux:** `base64 -w0 google-services.json` (di Mac cukup `base64 -i google-services.json`)

Setelah itu buka GitHub repo → **Settings → Secrets and variables → Actions → New repository secret**:
- Name: `GOOGLE_SERVICES_JSON_B64`
- Secret: tempel hasil base64 tadi

Selama secret ini ada, build APK berikutnya otomatis menyalakan push (`ENABLE_PUSH: true`).

## 4. Buat Service Account untuk mengirim pesan
1. Di Firebase, buka ⚙️ **Project settings → Service accounts**.
2. Klik **Generate new private key**, lalu unduh file JSON-nya.
   File ini rahasia. Jangan diunggah ke GitHub.

## 5. Buat Edge Function `send-push`
Pilih salah satu cara berikut.

**Cara A, lewat Dashboard (tanpa install apa pun):**
1. Supabase → **Edge Functions → Deploy a new function → Via Editor**.
2. Beri nama `send-push`, lalu tempel seluruh isi `supabase/functions/send-push/index.ts` dan klik **Deploy**.
3. Buka function tersebut → **Details**, lalu **matikan "Verify JWT"** (Enforce JWT verification = off) dan simpan.
   Keamanannya tetap terjaga karena function memakai header rahasia `x-push-secret`.

**Cara B, lewat CLI:**
```
supabase functions deploy send-push --no-verify-jwt
```

## 6. Isi secret Edge Function
Buka Supabase → **Edge Functions → Secrets** (atau **Project Settings → Edge Functions**), lalu tambahkan:

| Name | Value |
|---|---|
| `FCM_SERVICE_ACCOUNT` | seluruh isi file JSON service account dari langkah 4, mulai `{` sampai `}` |
| `PUSH_SECRET` | teks rahasia bebas buatanmu, misalnya `hs-7Kq9...` (minimal 20 karakter acak) |

`SUPABASE_URL` dan `SUPABASE_SERVICE_ROLE_KEY` sudah tersedia otomatis, jadi tidak perlu ditambahkan.

## 7. Hubungkan database ke function
Di **SQL Editor**, jalankan perintah berikut. Ganti `<project-ref>` dan isi rahasianya dengan teks `PUSH_SECRET` yang sama persis:
```sql
insert into push_config (id, url, secret)
values (1, 'https://<project-ref>.supabase.co/functions/v1/send-push', '<PUSH_SECRET-yang-sama>')
on conflict (id) do update set url = excluded.url, secret = excluded.secret;
```
`<project-ref>` adalah bagian depan URL Supabase-mu, misalnya `abcd1234` dari `https://abcd1234.supabase.co`.

## 8. Build & tes
1. Jalankan workflow **Build APK** di GitHub, lalu pasang APK baru di semua HP.
2. Buka app, masuk, lalu izinkan notifikasi saat diminta.
3. Cek di **Pengaturan → Push notification**. Statusnya harus hijau: *"Aktif di HP ini"*.
4. Tutup app di HP lain, lalu kirim chat atau gunakan **Kirim pemberitahuan**. Notifikasi akan muncul di HP tersebut.

### Kalau tidak muncul
- Supabase → Edge Functions → `send-push` → **Logs**:
  - `forbidden` berarti `PUSH_SECRET` berbeda dengan isi `push_config.secret`.
  - Error "invalid_grant" atau soal token berarti isi `FCM_SERVICE_ACCOUNT` salah. Pastikan seluruh JSON ikut ditempel.
- Tabel `push_tokens` kosong artinya APK dibangun tanpa secret `GOOGLE_SERVICES_JSON_B64`, atau izin notifikasi di HP ditolak.
- Di beberapa HP (Xiaomi, Oppo, Vivo, Realme), aktifkan **Autostart** dan atur baterai Home-space ke **Tanpa batasan**.

---

## Suara chat & alarm SOS (v0.13)
- **Chat:** setiap chat masuk berbunyi dengan nada khusus Home-space (`hs_chat`). Saat app terbuka, nadanya diputar di dalam app dan muncul banner di atas layar.
- **SOS:** HP anggota keluarga **bergetar dan membunyikan alarm terus-menerus** sampai seseorang menekan **Matikan alarm**, baik dari notifikasi maupun dari layar merah di app. Suaranya memakai jalur *alarm*, jadi tetap berbunyi walau HP dalam mode senyap, kecuali mode *Jangan Ganggu* aktif.
  - Supaya alarm tetap berbunyi saat app **ditutup**, push notification harus sudah terpasang (langkah 1–8 di atas) dan Edge Function `send-push` versi terbaru sudah di-deploy ulang.
  - Tanpa push, alarm hanya berbunyi selama app masih terbuka atau berjalan di latar.
- Setelah memasang APK v0.13, cek di **Pengaturan HP → Aplikasi → Home-space → Notifikasi** bahwa kategori **"SOS darurat keluarga"** dan **"Chat keluarga"** dalam keadaan aktif.
