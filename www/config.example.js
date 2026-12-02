// Salin file ini menjadi `www/config.js` lalu isi nilainya.
// `config.js` TIDAK di-commit (lihat .gitignore) karena berisi kunci.
window.HOMESPACE_CONFIG = {
  // Dari Supabase > Project Settings > API
  SUPABASE_URL: "https://xxxxxxxx.supabase.co",
  SUPABASE_ANON_KEY: "eyJhbGciOi...",

  // Dari Google Cloud Console > Credentials > OAuth 2.0 Client (Web)
  // Dipakai untuk upload Brankas/Berkas ke Google Drive milik pengguna.
  GOOGLE_CLIENT_ID: "xxxxxxxx.apps.googleusercontent.com",

  // Folder induk di Google Drive untuk menyimpan berkas keluarga (boleh dikosongkan
  // -> otomatis dibuat folder "Home-space" di root Drive pengguna).
  DRIVE_ROOT_FOLDER_ID: ""
};
