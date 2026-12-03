-- Jalankan sekali di Supabase SQL Editor (aman diulang)
-- ----------------------------------------------------------------------------
-- v0.11 — Folder arsip Google Drive pilihan, hapus riwayat check-in
-- ----------------------------------------------------------------------------

-- Folder Google Drive tempat seluruh arsip keluarga disimpan (dipilih di app)
alter table households add column if not exists drive_folder_id   text;
alter table households add column if not exists drive_folder_name text;
alter table drive_files add column if not exists drive_folder_id text;

-- Riwayat check-in boleh dihapus orang tua (atau peminta)
drop policy if exists ci_delete on checkin_requests;
create policy ci_delete on checkin_requests for delete using (
  app_is_parent(household_id)
  or exists (select 1 from members m where m.id = requested_by and m.user_id = auth.uid()));
grant delete on checkin_requests to authenticated;

-- Foto check-in di storage boleh dihapus anggota yang login
drop policy if exists media_delete on storage.objects;
create policy media_delete on storage.objects for delete to authenticated using (bucket_id = 'media');
