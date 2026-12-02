-- ============================================================================
-- Home-space — skema database Supabase (PostgreSQL)
-- Jalankan di Supabase > SQL Editor. Aman dijalankan ulang (idempoten).
-- Semua data di-scope per "household" (rumah tangga) + Row Level Security (RLS).
-- ============================================================================

create extension if not exists "pgcrypto";

-- ----------------------------------------------------------------------------
-- 1. Rumah tangga & anggota
-- ----------------------------------------------------------------------------
create table if not exists households (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  invite_code text unique default encode(gen_random_bytes(4), 'hex'),
  created_by  uuid references auth.users (id),
  created_at  timestamptz default now()
);

-- Anggota. user_id boleh NULL untuk "profil tanpa akun" (kakek/nenek/anak kecil).
create table if not exists members (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  user_id      uuid references auth.users (id) on delete cascade,
  display_name text not null,
  role         text not null default 'child' check (role in ('parent','child','guest')),
  avatar_url   text,
  created_at   timestamptz default now(),
  unique (household_id, user_id)
);

-- Fungsi bantu (SECURITY DEFINER) agar policy tidak rekursif.
create or replace function app_is_member(hh uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from members m
    where m.household_id = hh and m.user_id = auth.uid()
  );
$$;

create or replace function app_is_parent(hh uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from members m
    where m.household_id = hh and m.user_id = auth.uid() and m.role = 'parent'
  );
$$;

create or replace function app_my_member_id(hh uuid)
returns uuid language sql security definer stable set search_path = public as $$
  select m.id from members m
  where m.household_id = hh and m.user_id = auth.uid() limit 1;
$$;

-- ----------------------------------------------------------------------------
-- 2. Keuangan — dompet, transaksi, anggaran
-- ----------------------------------------------------------------------------
create table if not exists wallets (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references households (id) on delete cascade,
  owner_member_id uuid references members (id) on delete set null,
  name            text not null,
  balance         bigint default 0,          -- dalam Rupiah (tanpa desimal)
  is_private      boolean default false,     -- private: hanya pemilik + orang tua
  created_at      timestamptz default now()
);

create table if not exists transactions (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  wallet_id    uuid references wallets (id) on delete set null,
  member_id    uuid references members (id) on delete set null,
  kind         text not null check (kind in ('income','expense')),
  amount       bigint not null,
  category     text,
  note         text,
  occurred_at  date not null default current_date,
  created_at   timestamptz default now()
);

create table if not exists budgets (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  category     text not null,
  amount       bigint not null,
  period       text default 'monthly',
  created_at   timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 3. Aset & investasi
-- ----------------------------------------------------------------------------
create table if not exists assets (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  type         text not null,  -- emas, saham, reksadana, deposito, kripto, dll
  name         text not null,
  quantity     numeric default 0,
  buy_price    bigint default 0,
  last_price   bigint default 0,
  updated_at   timestamptz default now(),
  created_at   timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 4. Kalender keluarga
-- ----------------------------------------------------------------------------
create table if not exists calendar_events (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  title        text not null,
  starts_at    timestamptz not null,
  ends_at      timestamptz,
  category     text,           -- tagihan, cicilan, pajak, arisan, sekolah, acara
  remind_days  int default 1,  -- ingatkan N hari sebelum
  owner_member_id uuid references members (id) on delete set null,
  is_private   boolean default false,
  created_at   timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 5. Goals & liburan
-- ----------------------------------------------------------------------------
create table if not exists goals (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  title        text not null,
  target_amount bigint not null,
  saved_amount  bigint default 0,
  target_date   date,
  image_url     text,
  created_at    timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 6. Ruang anak & uang saku
-- ----------------------------------------------------------------------------
create table if not exists allowance_accounts (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  mode         text default 'bimbingan' check (mode in ('celengan','bimbingan','mandiri')),
  balance      bigint default 0,
  created_at   timestamptz default now()
);

create table if not exists allowance_entries (
  id          uuid primary key default gen_random_uuid(),
  account_id  uuid not null references allowance_accounts (id) on delete cascade,
  amount      bigint not null,      -- + masuk, - keluar
  note        text,
  created_at  timestamptz default now()
);

create table if not exists wish_items (
  id          uuid primary key default gen_random_uuid(),
  account_id  uuid not null references allowance_accounts (id) on delete cascade,
  title       text not null,
  price       bigint,
  status      text default 'pending' check (status in ('pending','approved','rejected','bought')),
  created_at  timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 7. Rencana makan & belanja
-- ----------------------------------------------------------------------------
create table if not exists meals (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  meal_date    date not null,
  slot         text default 'makan_malam', -- sarapan, makan_siang, makan_malam
  menu         text not null,
  created_at   timestamptz default now()
);

create table if not exists shopping_items (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  title        text not null,
  qty          text,
  bought       boolean default false,
  created_at   timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 8. Chat keluarga & pengumuman (push/alert)
-- ----------------------------------------------------------------------------
create table if not exists chat_messages (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid references members (id) on delete set null,
  body         text not null,
  is_alert     boolean default false,  -- true = pengumuman penting (push/alert)
  created_at   timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 9. Check-in kamera (TERLIHAT & dengan izin anak)
--    Orang tua mengajukan permintaan; anak menyetujui & mengambil foto.
-- ----------------------------------------------------------------------------
create table if not exists checkin_requests (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references households (id) on delete cascade,
  requested_by    uuid references members (id) on delete set null,
  target_member_id uuid not null references members (id) on delete cascade,
  reason          text,
  status          text default 'pending' check (status in ('pending','approved','declined','done','expired')),
  media_url       text,   -- hasil foto (Supabase Storage / Drive)
  created_at      timestamptz default now(),
  responded_at    timestamptz
);

-- ----------------------------------------------------------------------------
-- 10. Pengawasan dalam-app: jadwal & lokasi (saat app dibuka, transparan)
-- ----------------------------------------------------------------------------
create table if not exists supervision_rules (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  kind         text not null check (kind in ('belajar','tidur')),
  start_time   time not null,
  end_time     time not null,
  days         int[] default '{1,2,3,4,5}',  -- 0=Min .. 6=Sab
  created_at   timestamptz default now()
);

create table if not exists location_pings (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  lat          double precision not null,
  lng          double precision not null,
  accuracy     double precision,
  created_at   timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- 11. Berkas / Brankas (metadata saja; file disimpan di Google Drive pengguna)
-- ----------------------------------------------------------------------------
create table if not exists drive_files (
  id            uuid primary key default gen_random_uuid(),
  household_id  uuid not null references households (id) on delete cascade,
  member_id     uuid references members (id) on delete set null,
  name          text not null,
  drive_file_id text not null,
  web_view_link text,
  mime_type     text,
  category      text default 'berkas',  -- 'brankas' utk dokumen penting
  is_vault      boolean default false,
  created_at    timestamptz default now()
);

-- ----------------------------------------------------------------------------
-- RLS — aktifkan & buat policy per-tabel
-- ----------------------------------------------------------------------------
alter table households       enable row level security;
alter table members          enable row level security;
alter table wallets          enable row level security;
alter table transactions     enable row level security;
alter table budgets          enable row level security;
alter table assets           enable row level security;
alter table calendar_events  enable row level security;
alter table goals            enable row level security;
alter table allowance_accounts enable row level security;
alter table allowance_entries  enable row level security;
alter table wish_items       enable row level security;
alter table meals            enable row level security;
alter table shopping_items   enable row level security;
alter table chat_messages    enable row level security;
alter table checkin_requests enable row level security;
alter table supervision_rules enable row level security;
alter table location_pings   enable row level security;
alter table drive_files      enable row level security;

-- households: anggota boleh lihat; pembuat boleh ubah.
drop policy if exists hh_select on households;
create policy hh_select on households for select using (app_is_member(id) or created_by = auth.uid());
drop policy if exists hh_insert on households;
create policy hh_insert on households for insert with check (created_by = auth.uid());
drop policy if exists hh_update on households;
create policy hh_update on households for update using (app_is_parent(id) or created_by = auth.uid());

-- members: anggota rumah tangga boleh lihat; orang tua boleh kelola.
drop policy if exists mb_select on members;
create policy mb_select on members for select using (app_is_member(household_id) or user_id = auth.uid());
drop policy if exists mb_insert on members;
create policy mb_insert on members for insert with check (app_is_parent(household_id) or user_id = auth.uid());
drop policy if exists mb_update on members;
create policy mb_update on members for update using (app_is_parent(household_id) or user_id = auth.uid());
drop policy if exists mb_delete on members;
create policy mb_delete on members for delete using (app_is_parent(household_id));

-- Macro policy sederhana untuk tabel ber-household_id biasa:
-- SELECT/INSERT/UPDATE/DELETE untuk semua anggota rumah tangga.
do $$
declare t text;
begin
  foreach t in array array[
    'transactions','budgets','assets','calendar_events','goals',
    'allowance_accounts','meals','shopping_items',
    'chat_messages','supervision_rules','location_pings','drive_files'
  ] loop
    execute format('drop policy if exists %1$s_all on %1$s', t);
    execute format(
      'create policy %1$s_all on %1$s for all using (app_is_member(household_id)) with check (app_is_member(household_id))', t);
  end loop;
end $$;

-- wallets: dompet private hanya untuk pemilik + orang tua; sisanya semua anggota.
drop policy if exists wl_select on wallets;
create policy wl_select on wallets for select using (
  app_is_member(household_id) and (
    is_private = false
    or owner_member_id = app_my_member_id(household_id)
    or app_is_parent(household_id)
  )
);
drop policy if exists wl_cud on wallets;
create policy wl_cud on wallets for all using (app_is_member(household_id)) with check (app_is_member(household_id));

-- allowance_entries & wish_items: di-scope lewat account_id -> allowance_accounts.household_id.
drop policy if exists ae_all on allowance_entries;
create policy ae_all on allowance_entries for all using (
  exists (select 1 from allowance_accounts a where a.id = account_id and app_is_member(a.household_id))
) with check (
  exists (select 1 from allowance_accounts a where a.id = account_id and app_is_member(a.household_id))
);

drop policy if exists wi_all on wish_items;
create policy wi_all on wish_items for all using (
  exists (select 1 from allowance_accounts a where a.id = account_id and app_is_member(a.household_id))
) with check (
  exists (select 1 from allowance_accounts a where a.id = account_id and app_is_member(a.household_id))
);

-- checkin_requests: anggota lihat; orang tua membuat; target (anak) merespons.
drop policy if exists ci_select on checkin_requests;
create policy ci_select on checkin_requests for select using (app_is_member(household_id));
drop policy if exists ci_insert on checkin_requests;
create policy ci_insert on checkin_requests for insert with check (app_is_parent(household_id));
drop policy if exists ci_update on checkin_requests;
create policy ci_update on checkin_requests for update using (app_is_member(household_id)) with check (app_is_member(household_id));

-- ----------------------------------------------------------------------------
-- Hak akses tabel untuk peran auth (RLS tetap membatasi baris per rumah tangga).
-- ----------------------------------------------------------------------------
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to anon, authenticated;
grant usage, select on all sequences in schema public to anon, authenticated;
alter default privileges in schema public
  grant select, insert, update, delete on tables to anon, authenticated;
alter default privileges in schema public
  grant usage, select on sequences to anon, authenticated;

-- ----------------------------------------------------------------------------
-- PIN unduh bersama: akun anak wajib memasukkan PIN keluarga saat mengunduh
-- berkas/brankas. Hash disimpan terpisah; anak tak bisa membacanya (RLS),
-- verifikasi dilakukan di server lewat RPC.
-- ----------------------------------------------------------------------------
create table if not exists family_secrets (
  household_id     uuid primary key references households (id) on delete cascade,
  download_pin_hash text,
  updated_at       timestamptz default now()
);
alter table family_secrets enable row level security;
drop policy if exists fs_parent on family_secrets;
create policy fs_parent on family_secrets for all
  using (app_is_parent(household_id)) with check (app_is_parent(household_id));

create or replace function set_download_pin(hh uuid, pin text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not app_is_parent(hh) then raise exception 'Hanya orang tua yang boleh mengatur PIN'; end if;
  insert into family_secrets (household_id, download_pin_hash, updated_at)
  values (hh, crypt(pin, gen_salt('bf')), now())
  on conflict (household_id) do update
    set download_pin_hash = excluded.download_pin_hash, updated_at = now();
end; $$;

create or replace function check_download_pin(hh uuid, pin text)
returns boolean language plpgsql security definer set search_path = public as $$
declare ok boolean;
begin
  if not app_is_member(hh) then return false; end if;
  select (download_pin_hash is not null and download_pin_hash = crypt(pin, download_pin_hash))
    into ok from family_secrets where household_id = hh;
  return coalesce(ok, false);
end; $$;

create or replace function has_download_pin(hh uuid)
returns boolean language sql security definer set search_path = public stable as $$
  select exists (select 1 from family_secrets where household_id = hh and download_pin_hash is not null);
$$;

grant execute on function set_download_pin(uuid, text) to authenticated;
grant execute on function check_download_pin(uuid, text) to authenticated;
grant execute on function has_download_pin(uuid) to authenticated;

-- ----------------------------------------------------------------------------
-- Kontak (undangan anak) & kontak darurat
-- ----------------------------------------------------------------------------
alter table members add column if not exists phone text;
alter table members add column if not exists email text;

create table if not exists emergency_contacts (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  label        text not null,
  phone        text,
  created_at   timestamptz default now()
);
alter table emergency_contacts enable row level security;
drop policy if exists ec_all on emergency_contacts;
create policy ec_all on emergency_contacts for all using (app_is_member(household_id)) with check (app_is_member(household_id));
grant select, insert, update, delete on emergency_contacts to anon, authenticated;

-- ----------------------------------------------------------------------------
-- v0.7 — Laporan keuangan: subkategori & pos anggaran 50/30/20
-- ----------------------------------------------------------------------------
alter table transactions add column if not exists sub_category text;
alter table transactions add column if not exists bucket text;  -- Kebutuhan | Keinginan | Investasi
create index if not exists transactions_hh_date on transactions (household_id, occurred_at desc);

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

-- ----------------------------------------------------------------------------
-- Realtime: aktifkan untuk chat & check-in agar update langsung masuk.
-- ----------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    create publication supabase_realtime;
  end if;
end $$;
do $$
declare t text;
begin
  foreach t in array array['chat_messages','checkin_requests'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- Selesai.
