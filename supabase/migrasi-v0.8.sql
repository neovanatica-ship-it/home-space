-- Jalankan sekali di Supabase SQL Editor (aman diulang)
-- ----------------------------------------------------------------------------
-- v0.8 — Izin upload Storage, kode undangan pribadi, perbaikan fungsi PIN
-- ----------------------------------------------------------------------------
-- Storage bucket 'media' (foto profil & foto check-in) — anggota yang login boleh unggah
drop policy if exists media_select on storage.objects;
drop policy if exists media_insert on storage.objects;
drop policy if exists media_update on storage.objects;
create policy media_select on storage.objects for select to authenticated using (bucket_id = 'media');
create policy media_insert on storage.objects for insert to authenticated with check (bucket_id = 'media');
create policy media_update on storage.objects for update to authenticated using (bucket_id = 'media') with check (bucket_id = 'media');

-- Kode undangan pribadi per anggota (istri, anak, dll)
alter table members add column if not exists invite_code text;
update members set invite_code = encode(gen_random_bytes(4), 'hex') where invite_code is null;
alter table members alter column invite_code set default encode(gen_random_bytes(4), 'hex');
create unique index if not exists members_invite_code_key on members (invite_code);

-- Gabung keluarga: kode pribadi (menyambungkan ke profil yang sudah dibuat orang tua)
-- atau kode keluarga (membuat anggota baru berperan Tamu, nanti diatur orang tua)
create or replace function join_household(code text, display text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v text := lower(trim(code)); hh uuid; mid uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login dulu'; end if;
  select id, household_id into mid, hh from members where invite_code = v and user_id is null limit 1;
  if mid is not null then
    if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then
      raise exception 'Akun ini sudah tergabung di keluarga tersebut';
    end if;
    update members set user_id = auth.uid(),
      display_name = coalesce(nullif(trim(display), ''), display_name) where id = mid;
    return hh;
  end if;
  select id into hh from households where invite_code = v;
  if hh is null then raise exception 'Kode undangan tidak ditemukan'; end if;
  if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then return hh; end if;
  insert into members (household_id, user_id, display_name, role)
  values (hh, auth.uid(), coalesce(nullif(trim(display), ''), 'Anggota'), 'guest');
  return hh;
end; $$;
grant execute on function join_household(text, text) to authenticated;

-- Fungsi PIN: crypt()/gen_salt() di Supabase ada di schema "extensions"
create or replace function set_download_pin(hh uuid, pin text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not app_is_parent(hh) then raise exception 'Hanya orang tua yang boleh mengatur PIN'; end if;
  insert into family_secrets (household_id, download_pin_hash, updated_at)
  values (hh, crypt(pin, gen_salt('bf')), now())
  on conflict (household_id) do update set download_pin_hash = excluded.download_pin_hash, updated_at = now();
end; $$;
create or replace function check_download_pin(hh uuid, pin text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare ok boolean;
begin
  if not app_is_member(hh) then return false; end if;
  select (download_pin_hash is not null and download_pin_hash = crypt(pin, download_pin_hash))
    into ok from family_secrets where household_id = hh;
  return coalesce(ok, false);
end; $$;

