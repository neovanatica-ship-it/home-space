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

-- ============================================================================
-- ----------------------------------------------------------------------------
-- v0.9 — Tampilan baru: sampul keluarga, kartu dompet, transfer, agenda selesai,
--        jurnal keluarga, pesan tersemat
-- ----------------------------------------------------------------------------

-- Sampul keluarga (foto atau gradasi warna)
alter table households add column if not exists cover_url   text;
alter table households add column if not exists cover_style text default 'maroon';

-- Profil anggota: sebutan di keluarga (Ayah, Ibu, Kakak, Kakek…) & tanggal lahir
alter table members add column if not exists family_role text;
alter table members add column if not exists birth_date  date;

-- Dompet tampil sebagai kartu
alter table wallets add column if not exists kind       text default 'bank';   -- bank | tunai | ewallet | tabungan
alter table wallets add column if not exists style      text default 'onyx';   -- onyx | silver | slate | plum | forest | ink
alter table wallets add column if not exists last4      text;
alter table wallets add column if not exists sort_order int  default 0;

-- Agenda: tanda selesai & untuk siapa
alter table calendar_events add column if not exists done      boolean default false;
alter table calendar_events add column if not exists member_id uuid references members (id) on delete set null;

-- Chat: pesan tersemat
alter table chat_messages add column if not exists pinned boolean default false;

-- Transfer antar dompet (tidak dihitung pemasukan/pengeluaran)
create table if not exists wallet_transfers (
  id             uuid primary key default gen_random_uuid(),
  household_id   uuid not null references households (id) on delete cascade,
  from_wallet_id uuid references wallets (id) on delete set null,
  to_wallet_id   uuid references wallets (id) on delete set null,
  amount         bigint not null,
  fee            bigint default 0,
  note           text,
  occurred_at    date default current_date,
  member_id      uuid references members (id) on delete set null,
  created_at     timestamptz default now()
);
alter table wallet_transfers enable row level security;
drop policy if exists wt_all on wallet_transfers;
create policy wt_all on wallet_transfers for all
  using (app_is_member(household_id)) with check (app_is_member(household_id));

-- Jurnal keluarga (Keluarga = semua anggota bisa baca, Pribadi = hanya penulis)
create table if not exists journal_entries (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid references members (id) on delete cascade,
  body         text not null,
  visibility   text not null default 'family' check (visibility in ('family','private')),
  created_at   timestamptz default now()
);
alter table journal_entries enable row level security;
drop policy if exists jr_select on journal_entries;
create policy jr_select on journal_entries for select using (
  app_is_member(household_id) and (
    visibility = 'family'
    or exists (select 1 from members m where m.id = member_id and m.user_id = auth.uid())));
drop policy if exists jr_insert on journal_entries;
create policy jr_insert on journal_entries for insert with check (
  app_is_member(household_id)
  and exists (select 1 from members m where m.id = member_id and m.user_id = auth.uid()));
drop policy if exists jr_update on journal_entries;
create policy jr_update on journal_entries for update using (
  exists (select 1 from members m where m.id = member_id and m.user_id = auth.uid()));
drop policy if exists jr_delete on journal_entries;
create policy jr_delete on journal_entries for delete using (
  exists (select 1 from members m where m.id = member_id and m.user_id = auth.uid())
  or (visibility = 'family' and app_is_parent(household_id)));

grant select, insert, update, delete on wallet_transfers, journal_entries to authenticated;

-- ============================================================================
-- ----------------------------------------------------------------------------
-- v0.10 — Kontrol Orang Tua (ala Family Link, transparan untuk anak)
--   perangkat anak, waktu layar, batas harian & per aplikasi, jam istirahat,
--   waktu sekolah, kunci HP, bunyikan HP, tempat keluarga (tiba/pergi),
--   permintaan waktu tambahan
-- ----------------------------------------------------------------------------

create table if not exists devices (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  name         text,
  model        text,
  android      text,
  app_version  text,
  battery      int,
  charging     boolean,
  perms        jsonb default '{}'::jsonb,
  last_seen    timestamptz,
  last_lat     double precision,
  last_lng     double precision,
  last_loc_at  timestamptz,
  created_at   timestamptz default now()
);

-- Rahasia perangkat: TIDAK bisa dibaca klien (RLS aktif tanpa policy)
create table if not exists device_secrets (
  device_id uuid primary key references devices (id) on delete cascade,
  secret    uuid not null default gen_random_uuid()
);

create table if not exists control_settings (
  member_id       uuid primary key references members (id) on delete cascade,
  household_id    uuid not null references households (id) on delete cascade,
  daily_limit_on  boolean default false,
  daily_limit_min int default 180,
  bonus_min       int default 0,
  bonus_date      date,
  downtime_on     boolean default false,
  downtime_start  text default '21:00',
  downtime_end    text default '05:00',
  downtime_days   int[] default '{0,1,2,3,4,5,6}',
  school_on       boolean default false,
  school_start    text default '07:00',
  school_end      text default '13:00',
  school_days     int[] default '{1,2,3,4,5}',
  locked          boolean default false,
  updated_at      timestamptz default now()
);

create table if not exists app_rules (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  pkg          text not null,
  label        text,
  mode         text not null check (mode in ('blocked','limit','unlimited')),
  minutes      int default 60,
  updated_at   timestamptz default now(),
  unique (member_id, pkg)
);

create table if not exists device_apps (
  device_id    uuid not null references devices (id) on delete cascade,
  household_id uuid not null references households (id) on delete cascade,
  pkg          text not null,
  label        text,
  icon         text,
  primary key (device_id, pkg)
);

create table if not exists device_usage (
  device_id    uuid not null references devices (id) on delete cascade,
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  day          date not null,
  total_min    int default 0,
  apps         jsonb default '[]'::jsonb,
  updated_at   timestamptz default now(),
  primary key (device_id, day)
);

create table if not exists device_commands (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  device_id    uuid not null references devices (id) on delete cascade,
  kind         text not null check (kind in ('sound','apps','sync')),
  created_by   uuid references members (id) on delete set null,
  created_at   timestamptz default now(),
  delivered_at timestamptz
);

create table if not exists family_places (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  name         text not null,
  lat          double precision not null,
  lng          double precision not null,
  radius_m     int default 150,
  created_by   uuid references members (id) on delete set null,
  created_at   timestamptz default now()
);

create table if not exists place_state (
  member_id uuid not null references members (id) on delete cascade,
  place_id  uuid not null references family_places (id) on delete cascade,
  inside    boolean,
  primary key (member_id, place_id)
);

create table if not exists place_events (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  place_id     uuid references family_places (id) on delete cascade,
  kind         text not null check (kind in ('arrive','leave')),
  created_at   timestamptz default now()
);

create table if not exists time_requests (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  minutes      int not null default 30,
  reason       text,
  status       text not null default 'pending' check (status in ('pending','approved','denied')),
  decided_by   uuid references members (id) on delete set null,
  created_at   timestamptz default now()
);

-- ---------------- RLS ----------------
alter table devices          enable row level security;
alter table device_secrets   enable row level security;
alter table control_settings enable row level security;
alter table app_rules        enable row level security;
alter table device_apps      enable row level security;
alter table device_usage     enable row level security;
alter table device_commands  enable row level security;
alter table family_places    enable row level security;
alter table place_state      enable row level security;
alter table place_events     enable row level security;
alter table time_requests    enable row level security;

drop policy if exists dv_sel on devices;           create policy dv_sel on devices for select using (app_is_member(household_id));
drop policy if exists dv_upd on devices;           create policy dv_upd on devices for update using (app_is_parent(household_id));
drop policy if exists dv_del on devices;           create policy dv_del on devices for delete using (app_is_parent(household_id));

drop policy if exists cs_sel on control_settings;  create policy cs_sel on control_settings for select using (app_is_member(household_id));
drop policy if exists cs_ins on control_settings;  create policy cs_ins on control_settings for insert with check (app_is_parent(household_id));
drop policy if exists cs_upd on control_settings;  create policy cs_upd on control_settings for update using (app_is_parent(household_id));

drop policy if exists ar_sel on app_rules;         create policy ar_sel on app_rules for select using (app_is_member(household_id));
drop policy if exists ar_all on app_rules;         create policy ar_all on app_rules for all using (app_is_parent(household_id)) with check (app_is_parent(household_id));

drop policy if exists da_sel on device_apps;       create policy da_sel on device_apps for select using (app_is_member(household_id));
drop policy if exists du_sel on device_usage;      create policy du_sel on device_usage for select using (app_is_member(household_id));

drop policy if exists dc_sel on device_commands;   create policy dc_sel on device_commands for select using (app_is_member(household_id));
drop policy if exists dc_ins on device_commands;   create policy dc_ins on device_commands for insert with check (app_is_parent(household_id));

drop policy if exists fp_sel on family_places;     create policy fp_sel on family_places for select using (app_is_member(household_id));
drop policy if exists fp_all on family_places;     create policy fp_all on family_places for all using (app_is_parent(household_id)) with check (app_is_parent(household_id));

drop policy if exists pe_sel on place_events;      create policy pe_sel on place_events for select using (app_is_member(household_id));
drop policy if exists pe_del on place_events;      create policy pe_del on place_events for delete using (app_is_parent(household_id));

drop policy if exists tr_sel on time_requests;     create policy tr_sel on time_requests for select using (app_is_member(household_id));
drop policy if exists tr_ins on time_requests;     create policy tr_ins on time_requests for insert with check (
  app_is_member(household_id) and exists (select 1 from members m where m.id = member_id and m.user_id = auth.uid()));
drop policy if exists tr_upd on time_requests;     create policy tr_upd on time_requests for update using (app_is_parent(household_id));

grant select, update, delete on devices to authenticated;
grant select, insert, update on control_settings to authenticated;
grant select, insert, update, delete on app_rules, family_places to authenticated;
grant select on device_apps, device_usage to authenticated;
grant select, insert on device_commands to authenticated;
grant select, delete on place_events to authenticated;
grant select, insert, update on time_requests to authenticated;

-- ---------------- Pasangkan HP anak (dipanggil dari app di HP anak) ----------------
create or replace function pair_device(p_name text, p_model text, p_android text, p_device uuid default null)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare m members%rowtype; d uuid; s uuid;
begin
  select * into m from members where user_id = auth.uid() order by created_at limit 1;
  if m.id is null then raise exception 'Akun ini belum menjadi anggota keluarga'; end if;
  if p_device is not null and exists (select 1 from devices where id = p_device and member_id = m.id) then
    d := p_device;
    update devices set name = coalesce(p_name, name), model = coalesce(p_model, model), android = coalesce(p_android, android) where id = d;
    delete from device_secrets where device_id = d;
  else
    insert into devices (household_id, member_id, name, model, android)
    values (m.household_id, m.id, coalesce(p_name, p_model), p_model, p_android) returning id into d;
  end if;
  insert into device_secrets (device_id) values (d) returning secret into s;
  insert into control_settings (member_id, household_id) values (m.id, m.household_id) on conflict do nothing;
  return json_build_object('device_id', d, 'secret', s, 'member_id', m.id, 'household_id', m.household_id);
end; $$;

-- ---------------- Sinkron berkala dari HP anak (dengan device secret) ----------------
create or replace function device_sync(p_device uuid, p_secret uuid, p_status jsonb, p_usage jsonb, p_apps jsonb, p_loc jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare dv devices%rowtype; st jsonb; rl jsonb; cmds jsonb; pl record; dist float8; ins boolean; was boolean; la float8; lo float8; acc float8;
begin
  select d.* into dv from devices d join device_secrets s on s.device_id = d.id where d.id = p_device and s.secret = p_secret;
  if dv.id is null then return jsonb_build_object('error', 'unpaired'); end if;

  update devices set last_seen = now(),
    battery     = coalesce((p_status->>'battery')::int, battery),
    charging    = coalesce((p_status->>'charging')::boolean, charging),
    perms       = coalesce(p_status->'perms', perms),
    app_version = coalesce(p_status->>'app_version', app_version),
    model       = coalesce(p_status->>'model', model),
    android     = coalesce(p_status->>'android', android)
  where id = dv.id;

  if p_usage is not null and jsonb_typeof(p_usage) = 'array' then
    insert into device_usage (device_id, household_id, member_id, day, total_min, apps, updated_at)
    select dv.id, dv.household_id, dv.member_id, (u->>'day')::date, coalesce((u->>'total_min')::int, 0), coalesce(u->'apps', '[]'::jsonb), now()
    from jsonb_array_elements(p_usage) u
    on conflict (device_id, day) do update set total_min = excluded.total_min, apps = excluded.apps, updated_at = now();
  end if;

  if p_apps is not null and jsonb_typeof(p_apps) = 'array' then
    delete from device_apps where device_id = dv.id;
    insert into device_apps (device_id, household_id, pkg, label, icon)
    select dv.id, dv.household_id, a->>'pkg', a->>'label', a->>'icon' from jsonb_array_elements(p_apps) a
    where a->>'pkg' is not null
    on conflict do nothing;
  end if;

  if p_loc is not null and jsonb_typeof(p_loc) = 'object' and (p_loc->>'lat') is not null then
    la := (p_loc->>'lat')::float8; lo := (p_loc->>'lng')::float8; acc := coalesce((p_loc->>'acc')::float8, 0);
    update devices set last_lat = la, last_lng = lo, last_loc_at = now() where id = dv.id;
    if not exists (select 1 from location_pings where member_id = dv.member_id and created_at > now() - interval '15 minutes') then
      insert into location_pings (household_id, member_id, lat, lng, accuracy) values (dv.household_id, dv.member_id, la, lo, acc);
    end if;
    for pl in select * from family_places where household_id = dv.household_id loop
      dist := 6371000 * 2 * asin(sqrt(power(sin(radians((la - pl.lat) / 2)), 2)
              + cos(radians(pl.lat)) * cos(radians(la)) * power(sin(radians((lo - pl.lng) / 2)), 2)));
      ins := dist <= greatest(pl.radius_m, 50) + least(acc, 200) * 0.5;
      was := null;
      select inside into was from place_state where member_id = dv.member_id and place_id = pl.id;
      if not found then
        insert into place_state (member_id, place_id, inside) values (dv.member_id, pl.id, ins);
      elsif was is distinct from ins then
        update place_state set inside = ins where member_id = dv.member_id and place_id = pl.id;
        insert into place_events (household_id, member_id, place_id, kind)
        values (dv.household_id, dv.member_id, pl.id, case when ins then 'arrive' else 'leave' end);
      end if;
    end loop;
  end if;

  select to_jsonb(c) into st from control_settings c where c.member_id = dv.member_id;
  select coalesce(jsonb_agg(jsonb_build_object('pkg', r.pkg, 'mode', r.mode, 'minutes', r.minutes)), '[]'::jsonb)
    into rl from app_rules r where r.member_id = dv.member_id;
  with x as (
    update device_commands set delivered_at = now()
    where device_id = dv.id and delivered_at is null and created_at > now() - interval '1 day'
    returning id, kind)
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind)), '[]'::jsonb) into cmds from x;

  return jsonb_build_object('settings', coalesce(st, '{}'::jsonb), 'rules', rl, 'commands', cmds, 'server_time', now());
end; $$;

revoke all on function pair_device(text, text, text, uuid) from public;
grant execute on function pair_device(text, text, text, uuid) to authenticated;
grant execute on function device_sync(uuid, uuid, jsonb, jsonb, jsonb, jsonb) to anon, authenticated;

-- Realtime untuk notifikasi orang tua (tiba/pergi, permintaan waktu, status perangkat)
do $$
declare t text;
begin
  foreach t in array array['place_events','time_requests','devices','device_usage','control_settings'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;


-- ===================== v0.11 =====================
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


-- ===================== v0.12 =====================
-- Jalankan sekali di Supabase SQL Editor (aman diulang)
-- ----------------------------------------------------------------------------
-- v0.12 — Kategori transaksi sendiri, nama panggilan, peringatan batas aplikasi,
--         push notification (Firebase) untuk chat & pemberitahuan
-- ----------------------------------------------------------------------------

alter table members add column if not exists nickname text;
alter table app_rules add column if not exists warn_min int default 0;
alter table app_rules add column if not exists warn_msg text;

-- Kategori/rincian transaksi tambahan buatan keluarga
create table if not exists tx_categories (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  kind         text not null check (kind in ('income','expense')),
  category     text not null,
  sub          text not null,
  bucket       text default 'Kebutuhan',
  created_by   uuid references members (id) on delete set null,
  created_at   timestamptz default now(),
  unique (household_id, kind, category, sub)
);
alter table tx_categories enable row level security;
drop policy if exists txc_sel on tx_categories; create policy txc_sel on tx_categories for select using (app_is_member(household_id));
drop policy if exists txc_ins on tx_categories; create policy txc_ins on tx_categories for insert with check (app_is_member(household_id));
drop policy if exists txc_del on tx_categories; create policy txc_del on tx_categories for delete using (
  app_is_parent(household_id) or exists (select 1 from members m where m.id = created_by and m.user_id = auth.uid()));
grant select, insert, delete on tx_categories to authenticated;

-- Token push (Firebase Cloud Messaging) per HP
create table if not exists push_tokens (
  token        text primary key,
  household_id uuid not null references households (id) on delete cascade,
  member_id    uuid not null references members (id) on delete cascade,
  platform     text default 'android',
  updated_at   timestamptz default now()
);
alter table push_tokens enable row level security;
drop policy if exists pt_own on push_tokens;
create policy pt_own on push_tokens for all
  using (exists (select 1 from members m where m.id = member_id and m.user_id = auth.uid()))
  with check (app_is_member(household_id) and exists (select 1 from members m where m.id = member_id and m.user_id = auth.uid()));
grant select, insert, update, delete on push_tokens to authenticated;

-- Pemberitahuan yang dikirim orang tua (ke semua / anggota tertentu)
create table if not exists notifications (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  sender_id    uuid references members (id) on delete set null,
  title        text not null,
  body         text,
  target_ids   uuid[],
  view         text,
  created_at   timestamptz default now()
);
alter table notifications enable row level security;
drop policy if exists nt_sel on notifications; create policy nt_sel on notifications for select using (app_is_member(household_id));
drop policy if exists nt_ins on notifications; create policy nt_ins on notifications for insert with check (app_is_parent(household_id));
drop policy if exists nt_del on notifications; create policy nt_del on notifications for delete using (app_is_parent(household_id));
grant select, insert, delete on notifications to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'notifications') then
    alter publication supabase_realtime add table public.notifications;
  end if;
end $$;

-- Sinkron HP anak: aturan aplikasi kini membawa peringatan custom orang tua
create or replace function device_sync(p_device uuid, p_secret uuid, p_status jsonb, p_usage jsonb, p_apps jsonb, p_loc jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare dv devices%rowtype; st jsonb; rl jsonb; cmds jsonb; pl record; dist float8; ins boolean; was boolean; la float8; lo float8; acc float8;
begin
  select d.* into dv from devices d join device_secrets s on s.device_id = d.id where d.id = p_device and s.secret = p_secret;
  if dv.id is null then return jsonb_build_object('error', 'unpaired'); end if;

  update devices set last_seen = now(),
    battery     = coalesce((p_status->>'battery')::int, battery),
    charging    = coalesce((p_status->>'charging')::boolean, charging),
    perms       = coalesce(p_status->'perms', perms),
    app_version = coalesce(p_status->>'app_version', app_version),
    model       = coalesce(p_status->>'model', model),
    android     = coalesce(p_status->>'android', android)
  where id = dv.id;

  if p_usage is not null and jsonb_typeof(p_usage) = 'array' then
    insert into device_usage (device_id, household_id, member_id, day, total_min, apps, updated_at)
    select dv.id, dv.household_id, dv.member_id, (u->>'day')::date, coalesce((u->>'total_min')::int, 0), coalesce(u->'apps', '[]'::jsonb), now()
    from jsonb_array_elements(p_usage) u
    on conflict (device_id, day) do update set total_min = excluded.total_min, apps = excluded.apps, updated_at = now();
  end if;

  if p_apps is not null and jsonb_typeof(p_apps) = 'array' then
    delete from device_apps where device_id = dv.id;
    insert into device_apps (device_id, household_id, pkg, label, icon)
    select dv.id, dv.household_id, a->>'pkg', a->>'label', a->>'icon' from jsonb_array_elements(p_apps) a
    where a->>'pkg' is not null
    on conflict do nothing;
  end if;

  if p_loc is not null and jsonb_typeof(p_loc) = 'object' and (p_loc->>'lat') is not null then
    la := (p_loc->>'lat')::float8; lo := (p_loc->>'lng')::float8; acc := coalesce((p_loc->>'acc')::float8, 0);
    update devices set last_lat = la, last_lng = lo, last_loc_at = now() where id = dv.id;
    if not exists (select 1 from location_pings where member_id = dv.member_id and created_at > now() - interval '15 minutes') then
      insert into location_pings (household_id, member_id, lat, lng, accuracy) values (dv.household_id, dv.member_id, la, lo, acc);
    end if;
    for pl in select * from family_places where household_id = dv.household_id loop
      dist := 6371000 * 2 * asin(sqrt(power(sin(radians((la - pl.lat) / 2)), 2)
              + cos(radians(pl.lat)) * cos(radians(la)) * power(sin(radians((lo - pl.lng) / 2)), 2)));
      ins := dist <= greatest(pl.radius_m, 50) + least(acc, 200) * 0.5;
      was := null;
      select inside into was from place_state where member_id = dv.member_id and place_id = pl.id;
      if not found then
        insert into place_state (member_id, place_id, inside) values (dv.member_id, pl.id, ins);
      elsif was is distinct from ins then
        update place_state set inside = ins where member_id = dv.member_id and place_id = pl.id;
        insert into place_events (household_id, member_id, place_id, kind)
        values (dv.household_id, dv.member_id, pl.id, case when ins then 'arrive' else 'leave' end);
      end if;
    end loop;
  end if;

  select to_jsonb(c) into st from control_settings c where c.member_id = dv.member_id;
  select coalesce(jsonb_agg(jsonb_build_object('pkg', r.pkg, 'label', r.label, 'mode', r.mode, 'minutes', r.minutes, 'warn_min', coalesce(r.warn_min, 0), 'warn_msg', r.warn_msg)), '[]'::jsonb)
    into rl from app_rules r where r.member_id = dv.member_id;
  with x as (
    update device_commands set delivered_at = now()
    where device_id = dv.id and delivered_at is null and created_at > now() - interval '1 day'
    returning id, kind)
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind)), '[]'::jsonb) into cmds from x;

  return jsonb_build_object('settings', coalesce(st, '{}'::jsonb), 'rules', rl, 'commands', cmds, 'server_time', now());
end; $$;
grant execute on function device_sync(uuid, uuid, jsonb, jsonb, jsonb, jsonb) to anon, authenticated;

-- ---------------- Push: kirim ke Edge Function "send-push" lewat pg_net ----------------
create extension if not exists pg_net with schema extensions;

create table if not exists push_config (
  id     int primary key default 1 check (id = 1),
  url    text not null,
  secret text not null
);
alter table push_config enable row level security;   -- tanpa policy: tidak bisa dibaca klien

create or replace function push_dispatch() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare c push_config%rowtype;
begin
  select * into c from push_config where id = 1;
  if c.url is null then return new; end if;
  perform net.http_post(
    url := c.url,
    body := jsonb_build_object('type', tg_op, 'table', tg_table_name, 'record', to_jsonb(new)),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', c.secret),
    timeout_milliseconds := 5000);
  return new;
exception when others then
  return new;
end; $$;

do $$
declare t text;
begin
  foreach t in array array['chat_messages','notifications','checkin_requests','time_requests','place_events'] loop
    execute format('drop trigger if exists trg_push on public.%I', t);
    execute format('create trigger trg_push after insert on public.%I for each row execute function push_dispatch()', t);
  end loop;
end $$;

-- SETELAH Edge Function "send-push" dibuat, isi alamat & rahasianya (ganti teks <...>):
-- insert into push_config (id, url, secret)
-- values (1, 'https://<project-ref>.supabase.co/functions/v1/send-push', '<rahasia-bebas-yang-sama-dengan-PUSH_SECRET>')
-- on conflict (id) do update set url = excluded.url, secret = excluded.secret;


-- ===================== v0.13 =====================
-- =====================================================================
-- Home-space v0.13 — Goals terhubung ke Keuangan (tabungan keluarga)
-- Jalankan sekali di Supabase SQL Editor. Aman dijalankan ulang.
-- =====================================================================
alter table goals add column if not exists emoji text;
alter table goals add column if not exists monthly_plan bigint default 0;   -- rencana setoran per bulan
alter table goals add column if not exists wallet_id uuid references wallets (id) on delete set null;  -- dompet sumber bawaan
alter table transactions add column if not exists goal_id uuid references goals (id) on delete set null;
create index if not exists transactions_goal_idx on transactions (goal_id) where goal_id is not null;



-- ===================== v0.14 =====================
-- =====================================================================
-- Home-space v0.14 — Tagihan rutin, perpanjangan dokumen, servis berkala
-- Jalankan sekali di Supabase SQL Editor. Aman dijalankan ulang.
-- =====================================================================
create table if not exists reminders (
  id              uuid primary key default gen_random_uuid(),
  household_id    uuid not null references households (id) on delete cascade,
  kind            text not null check (kind in ('bill','renewal','service')),
  title           text not null,
  emoji           text,
  amount          bigint default 0,                 -- perkiraan biaya / tagihan (budget)
  category        text,
  sub_category    text,
  bucket          text,
  wallet_id       uuid references wallets (id) on delete set null,
  member_id       uuid references members (id) on delete set null,   -- pemilik (mis. paspor milik siapa)
  due_day         int check (due_day between 1 and 31),              -- tagihan: tanggal bayar tiap bulan
  due_date        date,                                              -- perpanjangan/servis: jatuh tempo berikutnya
  interval_months int default 1,                                     -- masa berlaku / interval servis
  remind_days     int default 3,                                     -- ingatkan H-n
  last_done       date,
  vendor          text,
  note            text,
  active          boolean default true,
  created_by      uuid references members (id) on delete set null,
  created_at      timestamptz default now()
);
create index if not exists reminders_hh_idx on reminders (household_id);

create table if not exists reminder_logs (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  reminder_id  uuid not null references reminders (id) on delete cascade,
  period       text,                       -- tagihan: 'YYYY-MM'; lainnya: tanggal jatuh tempo yang diselesaikan
  done_on      date default current_date,
  amount       bigint default 0,
  tx_id        uuid references transactions (id) on delete set null,
  member_id    uuid references members (id) on delete set null,
  note         text,
  created_at   timestamptz default now()
);
create index if not exists reminder_logs_rem_idx on reminder_logs (reminder_id, period);

alter table reminders     enable row level security;
alter table reminder_logs enable row level security;
drop policy if exists reminders_all on reminders;
create policy reminders_all on reminders for all using (app_is_member(household_id)) with check (app_is_member(household_id));
drop policy if exists reminder_logs_all on reminder_logs;
create policy reminder_logs_all on reminder_logs for all using (app_is_member(household_id)) with check (app_is_member(household_id));


-- ===================== v0.15 (keamanan) =====================
-- =====================================================================
-- Home-space v0.15 — PENGERASAN KEAMANAN (hasil audit)
-- Jalankan sekali di Supabase SQL Editor. Aman dijalankan ulang.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Anggota: cegah anak/tamu menaikkan dirinya menjadi "orang tua"
--    (sebelumnya mb_update mengizinkan siapa pun mengubah barisnya sendiri,
--     termasuk kolom role), dan cegah orang luar memasukkan diri ke keluarga lain.
-- ---------------------------------------------------------------------
create or replace function members_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;                -- service role / tugas server
  if app_is_parent(old.household_id) then
    new.household_id := old.household_id;
    if old.role = 'parent' and new.role is distinct from 'parent'
       and not exists (select 1 from members x where x.household_id = old.household_id and x.role = 'parent' and x.id <> old.id) then
      raise exception 'Keluarga harus punya minimal satu orang tua';
    end if;
    return new;
  end if;
  -- bukan orang tua: hanya boleh mengubah profil sendiri (nama, foto, kontak, panggilan)
  new.role := old.role;
  new.household_id := old.household_id;
  new.invite_code := old.invite_code;
  if old.user_id is not null then new.user_id := old.user_id; end if;   -- klaim undangan (user_id kosong → diisi) tetap boleh
  return new;
end; $$;
drop trigger if exists trg_members_guard on members;
create trigger trg_members_guard before update on members for each row execute function members_guard();

drop policy if exists mb_insert on members;
create policy mb_insert on members for insert with check (
  app_is_parent(household_id)
  or (user_id = auth.uid() and exists (select 1 from households h where h.id = household_id and h.created_by = auth.uid()))
);

-- ---------------------------------------------------------------------
-- 2. Dompet privat: policy "for all" lama ikut berlaku untuk SELECT sehingga
--    dompet privat terlihat semua anggota. Dipecah per perintah.
-- ---------------------------------------------------------------------
drop policy if exists wl_cud on wallets;
drop policy if exists wl_ins on wallets;
drop policy if exists wl_upd on wallets;
drop policy if exists wl_del on wallets;
create policy wl_ins on wallets for insert with check (app_is_member(household_id));
create policy wl_upd on wallets for update using (
  app_is_member(household_id) and (is_private = false or owner_member_id = app_my_member_id(household_id) or app_is_parent(household_id)));
create policy wl_del on wallets for delete using (app_is_parent(household_id) or owner_member_id = app_my_member_id(household_id));

-- ---------------------------------------------------------------------
-- 3. Chat: tidak bisa mengirim atas nama orang lain (termasuk SOS palsu),
--    hanya penulis/orang tua yang boleh mengubah atau menghapus pesan.
-- ---------------------------------------------------------------------
drop policy if exists chat_messages_all on chat_messages;
drop policy if exists cm_sel on chat_messages;
drop policy if exists cm_ins on chat_messages;
drop policy if exists cm_upd on chat_messages;
drop policy if exists cm_del on chat_messages;
create policy cm_sel on chat_messages for select using (app_is_member(household_id));
create policy cm_ins on chat_messages for insert with check (app_is_member(household_id) and member_id = app_my_member_id(household_id));
create policy cm_upd on chat_messages for update using (app_is_parent(household_id) or member_id = app_my_member_id(household_id));
create policy cm_del on chat_messages for delete using (app_is_parent(household_id) or member_id = app_my_member_id(household_id));

-- ---------------------------------------------------------------------
-- 4. Transaksi: semua anggota boleh mencatat; ubah/hapus hanya pencatat atau orang tua.
-- ---------------------------------------------------------------------
drop policy if exists transactions_all on transactions;
drop policy if exists tx_sel on transactions;
drop policy if exists tx_ins on transactions;
drop policy if exists tx_upd on transactions;
drop policy if exists tx_del on transactions;
create policy tx_sel on transactions for select using (app_is_member(household_id));
create policy tx_ins on transactions for insert with check (app_is_member(household_id));
create policy tx_upd on transactions for update using (app_is_parent(household_id) or member_id = app_my_member_id(household_id));
create policy tx_del on transactions for delete using (app_is_parent(household_id) or member_id = app_my_member_id(household_id));

-- ---------------------------------------------------------------------
-- 5. Lokasi: tidak bisa mengirim titik lokasi atas nama anggota lain.
-- ---------------------------------------------------------------------
drop policy if exists location_pings_all on location_pings;
drop policy if exists lp_sel on location_pings;
drop policy if exists lp_ins on location_pings;
drop policy if exists lp_del on location_pings;
create policy lp_sel on location_pings for select using (app_is_member(household_id));
create policy lp_ins on location_pings for insert with check (app_is_member(household_id) and member_id = app_my_member_id(household_id));
create policy lp_del on location_pings for delete using (app_is_parent(household_id) or member_id = app_my_member_id(household_id));

-- ---------------------------------------------------------------------
-- 6. Check-in: hanya anggota yang diminta (atau orang tua) yang boleh menjawab.
-- ---------------------------------------------------------------------
drop policy if exists ci_update on checkin_requests;
create policy ci_update on checkin_requests for update
  using (app_is_parent(household_id) or target_member_id = app_my_member_id(household_id))
  with check (app_is_member(household_id));

-- ---------------------------------------------------------------------
-- 7. Pemberitahuan: pengirim harus dirinya sendiri.
-- ---------------------------------------------------------------------
drop policy if exists nt_ins on notifications;
create policy nt_ins on notifications for insert with check (app_is_parent(household_id) and sender_id = app_my_member_id(household_id));

-- ---------------------------------------------------------------------
-- 8. Kontak darurat: semua boleh melihat, hanya orang tua yang mengubah.
-- ---------------------------------------------------------------------
drop policy if exists ec_all on emergency_contacts;
drop policy if exists ec_sel on emergency_contacts;
drop policy if exists ec_write on emergency_contacts;
create policy ec_sel on emergency_contacts for select using (app_is_member(household_id));
create policy ec_write on emergency_contacts for all using (app_is_parent(household_id)) with check (app_is_parent(household_id));

-- ---------------------------------------------------------------------
-- 9. Tagihan & pengingat: hapus hanya oleh pembuat atau orang tua.
-- ---------------------------------------------------------------------
drop policy if exists reminders_all on reminders;
drop policy if exists rm_sel on reminders;
drop policy if exists rm_ins on reminders;
drop policy if exists rm_upd on reminders;
drop policy if exists rm_del on reminders;
create policy rm_sel on reminders for select using (app_is_member(household_id));
create policy rm_ins on reminders for insert with check (app_is_member(household_id));
create policy rm_upd on reminders for update using (app_is_member(household_id));
create policy rm_del on reminders for delete using (app_is_parent(household_id) or created_by = app_my_member_id(household_id));
drop policy if exists reminder_logs_all on reminder_logs;
drop policy if exists rl_sel on reminder_logs;
drop policy if exists rl_ins on reminder_logs;
drop policy if exists rl_del on reminder_logs;
create policy rl_sel on reminder_logs for select using (app_is_member(household_id));
create policy rl_ins on reminder_logs for insert with check (app_is_member(household_id));
create policy rl_del on reminder_logs for delete using (app_is_parent(household_id) or member_id = app_my_member_id(household_id));

-- ---------------------------------------------------------------------
-- 10. Storage "media": sebelumnya SEMUA pengguna login (keluarga mana pun)
--     bisa membaca/menimpa/menghapus foto. Sekarang dibatasi per keluarga
--     berdasarkan folder: <household>/…, avatars/<household>/…, covers/<household>.jpg
-- ---------------------------------------------------------------------
create or replace function app_media_hh(p text) returns uuid
language sql immutable set search_path = public as $$
  select case
    when p ~* '^avatars/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/' then split_part(p, '/', 2)::uuid
    when p ~* '^covers/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.' then substring(p from '^covers/([0-9a-fA-F-]{36})')::uuid
    when p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/' then split_part(p, '/', 1)::uuid
    else null end;
$$;
drop policy if exists media_select on storage.objects;
drop policy if exists media_insert on storage.objects;
drop policy if exists media_update on storage.objects;
drop policy if exists media_delete on storage.objects;
create policy media_select on storage.objects for select to authenticated using (bucket_id = 'media' and app_is_member(app_media_hh(name)));
create policy media_insert on storage.objects for insert to authenticated with check (bucket_id = 'media' and app_is_member(app_media_hh(name)));
create policy media_update on storage.objects for update to authenticated using (bucket_id = 'media' and app_is_member(app_media_hh(name))) with check (bucket_id = 'media' and app_is_member(app_media_hh(name)));
create policy media_delete on storage.objects for delete to authenticated using (bucket_id = 'media' and app_is_member(app_media_hh(name)));

-- ---------------------------------------------------------------------
-- 11. PIN unduh: batasi tebakan (5x salah → terkunci 10 menit) & sembunyikan
--     status PIN dari yang bukan anggota.
-- ---------------------------------------------------------------------
alter table family_secrets add column if not exists fail_count int default 0;
alter table family_secrets add column if not exists locked_until timestamptz;
create or replace function check_download_pin(hh uuid, pin text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare r family_secrets%rowtype; ok boolean;
begin
  if not app_is_member(hh) then return false; end if;
  select * into r from family_secrets where household_id = hh;
  if r.household_id is null or r.download_pin_hash is null then return false; end if;
  if r.locked_until is not null and r.locked_until > now() then
    raise exception 'Terlalu banyak percobaan. Coba lagi setelah %', to_char(r.locked_until at time zone 'Asia/Jakarta', 'HH24:MI');
  end if;
  ok := r.download_pin_hash = crypt(pin, r.download_pin_hash);
  if ok then
    update family_secrets set fail_count = 0, locked_until = null where household_id = hh;
  else
    update family_secrets set fail_count = coalesce(fail_count, 0) + 1,
      locked_until = case when coalesce(fail_count, 0) + 1 >= 5 then now() + interval '10 minutes' else null end
    where household_id = hh;
    update family_secrets set fail_count = 0 where household_id = hh and locked_until is not null;
  end if;
  return ok;
end; $$;
create or replace function has_download_pin(hh uuid)
returns boolean language sql security definer set search_path = public stable as $$
  select app_is_member(hh) and exists (select 1 from family_secrets where household_id = hh and download_pin_hash is not null);
$$;

-- ---------------------------------------------------------------------
-- 12. Saldo dompet & goal diperbarui secara atomik (mencegah saldo hilang saat
--     dua orang mencatat bersamaan). RLS tetap berlaku (security invoker).
-- ---------------------------------------------------------------------
create or replace function wallet_adjust(p_id uuid, p_delta bigint) returns bigint
language sql security invoker set search_path = public as $$
  update wallets set balance = coalesce(balance, 0) + p_delta where id = p_id returning balance;
$$;
create or replace function goal_adjust(p_id uuid, p_delta bigint) returns bigint
language sql security invoker set search_path = public as $$
  update goals set saved_amount = greatest(0, coalesce(saved_amount, 0) + p_delta) where id = p_id returning saved_amount;
$$;
grant execute on function wallet_adjust(uuid, bigint) to authenticated;
grant execute on function goal_adjust(uuid, bigint) to authenticated;


-- ===================== v0.16 =====================
-- =====================================================================
-- Home-space v0.16 — Bergabung lewat QR & persetujuan orang tua,
-- gabungkan akun dobel, keluar keluarga, realtime anggota.
-- Jalankan sekali di Supabase SQL Editor. Aman dijalankan ulang.
-- =====================================================================

-- 0. Penjaga anggota: fungsi server tepercaya (SECURITY DEFINER) boleh mengubah,
--    pembaruan langsung dari aplikasi tetap dibatasi seperti v0.15.
-- (SECURITY INVOKER: current_user = 'authenticated' untuk update langsung dari app,
--  = pemilik fungsi saat dipanggil dari fungsi server seperti join/approve/merge)
create or replace function members_guard() returns trigger
language plpgsql security invoker set search_path = public as $$
begin
  if auth.uid() is null or current_user not in ('authenticated', 'anon') then return new; end if;
  if app_is_parent(old.household_id) then
    new.household_id := old.household_id;
    if old.role = 'parent' and new.role is distinct from 'parent'
       and not exists (select 1 from members x where x.household_id = old.household_id and x.role = 'parent' and x.id <> old.id) then
      raise exception 'Keluarga harus punya minimal satu orang tua';
    end if;
    return new;
  end if;
  new.role := old.role;
  new.household_id := old.household_id;
  new.invite_code := old.invite_code;
  if old.user_id is not null then new.user_id := old.user_id; end if;
  return new;
end; $$;

-- 1. Permintaan bergabung (dari kode keluarga) — orang tua menyetujui & memilih profilnya
create table if not exists join_requests (
  id           uuid primary key default gen_random_uuid(),
  household_id uuid not null references households (id) on delete cascade,
  user_id      uuid not null references auth.users (id) on delete cascade,
  display_name text,
  email        text,
  member_id    uuid references members (id) on delete set null,   -- profil yang dipilih pemohon ("Saya adalah …")
  status       text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_at   timestamptz default now(),
  decided_at   timestamptz,
  decided_by   uuid references members (id) on delete set null
);
create index if not exists join_requests_hh_idx on join_requests (household_id, status);
create unique index if not exists join_requests_one_pending on join_requests (household_id, user_id) where status = 'pending';
alter table join_requests enable row level security;
drop policy if exists jr_sel on join_requests;
drop policy if exists jr_del on join_requests;
create policy jr_sel on join_requests for select using (user_id = auth.uid() or app_is_parent(household_id));
create policy jr_del on join_requests for delete using (user_id = auth.uid() or app_is_parent(household_id));
-- insert/update hanya lewat fungsi di bawah

-- 2. Lihat isi kode sebelum bergabung (kode pribadi → profilnya; kode keluarga → daftar profil yang belum terhubung)
create or replace function join_lookup(code text)
returns json language plpgsql security definer set search_path = public stable as $$
declare v text := lower(regexp_replace(trim(code), '^(hsj1:|homespace:)', '', 'i')); m members%rowtype; h households%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login dulu'; end if;
  select * into m from members where invite_code = v limit 1;
  if m.id is not null then
    if m.user_id is not null and m.user_id <> auth.uid() then raise exception 'Profil ini sudah terhubung ke akun lain. Minta orang tua membuat kode baru.'; end if;
    select * into h from households where id = m.household_id;
    return json_build_object('type','member','code',v,'household',h.name,
      'member', json_build_object('id',m.id,'display_name',m.display_name,'nickname',m.nickname,'family_role',m.family_role,'role',m.role));
  end if;
  select * into h from households where invite_code = v;
  if h.id is null then raise exception 'Kode tidak ditemukan. Periksa lagi atau minta QR dari orang tua.'; end if;
  return json_build_object('type','household','code',v,'household',h.name,
    'profiles', coalesce((select json_agg(json_build_object('id',x.id,'display_name',x.display_name,'nickname',x.nickname,'family_role',x.family_role,'role',x.role) order by x.role, x.created_at)
                          from members x where x.household_id = h.id and x.user_id is null), '[]'::json));
end; $$;
grant execute on function join_lookup(text) to authenticated;

-- 3. Gabung: kode pribadi → langsung menjadi profil itu; kode keluarga → permintaan (menunggu orang tua)
create or replace function join_household(code text, display text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v text := lower(regexp_replace(trim(code), '^(hsj1:|homespace:)', '', 'i')); hh uuid; mid uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login dulu'; end if;
  select id, household_id into mid, hh from members where invite_code = v and user_id is null limit 1;
  if mid is not null then
    if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then
      raise exception 'Akun ini sudah tergabung di keluarga tersebut. Minta orang tua memakai "Gabungkan ke profil".';
    end if;
    update members set user_id = auth.uid() where id = mid;
    update join_requests set status = 'approved', decided_at = now() where household_id = hh and user_id = auth.uid() and status = 'pending';
    return hh;
  end if;
  select id into hh from households where invite_code = v;
  if hh is null then raise exception 'Kode tidak ditemukan'; end if;
  if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then return hh; end if;
  perform request_join(v, null, display);   -- kode keluarga: menunggu persetujuan orang tua (tidak lagi membuat "Tamu" otomatis)
  return null;
end; $$;
grant execute on function join_household(text, text) to authenticated;

create or replace function request_join(code text, p_member uuid default null, display text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v text := lower(regexp_replace(trim(code), '^(hsj1:|homespace:)', '', 'i')); hh uuid; rid uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login dulu'; end if;
  select id into hh from households where invite_code = v;
  if hh is null then raise exception 'Kode keluarga tidak ditemukan'; end if;
  if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then raise exception 'Kamu sudah tergabung di keluarga ini'; end if;
  if p_member is not null and not exists (select 1 from members where id = p_member and household_id = hh and user_id is null) then
    raise exception 'Profil itu sudah terhubung ke akun lain';
  end if;
  delete from join_requests where household_id = hh and user_id = auth.uid() and status = 'pending';
  insert into join_requests (household_id, user_id, display_name, email, member_id)
  values (hh, auth.uid(), nullif(trim(display), ''), coalesce(auth.jwt() ->> 'email', ''), p_member)
  returning id into rid;
  return rid;
end; $$;
grant execute on function request_join(text, uuid, text) to authenticated;

-- status permintaan milik pengguna yang sedang login (layar "menunggu persetujuan")
create or replace function my_join_request()
returns json language sql security definer set search_path = public stable as $$
  select json_build_object('id', r.id, 'status', r.status, 'household', h.name, 'created_at', r.created_at,
                           'member', (select display_name from members where id = r.member_id))
  from join_requests r join households h on h.id = r.household_id
  where r.user_id = auth.uid() order by r.created_at desc limit 1;
$$;
grant execute on function my_join_request() to authenticated;

-- 4. Orang tua menyetujui: hubungkan ke profil yang ada, atau buat profil baru dengan peran tertentu
create or replace function approve_join(p_req uuid, p_member uuid default null, p_role text default 'guest')
returns uuid language plpgsql security definer set search_path = public as $$
declare r join_requests%rowtype; mid uuid;
begin
  select * into r from join_requests where id = p_req;
  if r.id is null or r.status <> 'pending' then raise exception 'Permintaan tidak ditemukan atau sudah diproses'; end if;
  if not app_is_parent(r.household_id) then raise exception 'Hanya orang tua yang bisa menyetujui'; end if;
  if exists (select 1 from members where household_id = r.household_id and user_id = r.user_id) then
    update join_requests set status = 'approved', decided_at = now(), decided_by = app_my_member_id(r.household_id) where id = p_req;
    return (select id from members where household_id = r.household_id and user_id = r.user_id);
  end if;
  if p_member is not null then
    update members set user_id = r.user_id where id = p_member and household_id = r.household_id and user_id is null returning id into mid;
    if mid is null then raise exception 'Profil itu sudah terhubung ke akun lain'; end if;
  else
    insert into members (household_id, user_id, display_name, role, email)
    values (r.household_id, r.user_id, coalesce(r.display_name, 'Anggota'), case when p_role in ('parent','child','guest') then p_role else 'guest' end, nullif(r.email, ''))
    returning id into mid;
  end if;
  update join_requests set status = 'approved', member_id = mid, decided_at = now(), decided_by = app_my_member_id(r.household_id) where id = p_req;
  return mid;
end; $$;
grant execute on function approve_join(uuid, uuid, text) to authenticated;

create or replace function reject_join(p_req uuid)
returns void language plpgsql security definer set search_path = public as $$
declare hh uuid;
begin
  select household_id into hh from join_requests where id = p_req;
  if hh is null or not app_is_parent(hh) then raise exception 'Tidak diizinkan'; end if;
  update join_requests set status = 'rejected', decided_at = now(), decided_by = app_my_member_id(hh) where id = p_req;
end; $$;
grant execute on function reject_join(uuid) to authenticated;

-- 5. Gabungkan akun dobel: akun yang terlanjur masuk sebagai anggota baru dipindah ke profil yang sudah disiapkan.
--    Semua data milik anggota baru (chat, transaksi, dll) ikut dipindahkan, lalu anggota baru dihapus.
create or replace function merge_member(p_src uuid, p_dst uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare s members%rowtype; d members%rowtype; uid uuid; fk record;
begin
  select * into s from members where id = p_src;
  select * into d from members where id = p_dst;
  if s.id is null or d.id is null or s.household_id <> d.household_id then raise exception 'Anggota tidak ditemukan'; end if;
  if not app_is_parent(s.household_id) then raise exception 'Hanya orang tua yang bisa menggabungkan'; end if;
  if s.id = d.id then raise exception 'Pilih profil yang berbeda'; end if;
  if d.user_id is not null then raise exception 'Profil tujuan sudah terhubung ke akun lain'; end if;
  if s.user_id = auth.uid() then raise exception 'Tidak bisa menggabungkan akunmu sendiri dari sini'; end if;
  for fk in
    select c.conrelid::regclass as tbl, a.attname as col
    from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
    where c.contype = 'f' and c.confrelid = 'public.members'::regclass and c.conrelid <> 'public.members'::regclass
  loop
    begin
      execute format('update %s set %I = $1 where %I = $2', fk.tbl, fk.col, fk.col) using p_dst, p_src;
    exception when unique_violation then
      execute format('delete from %s where %I = $1', fk.tbl, fk.col) using p_src;
    end;
  end loop;
  uid := s.user_id;
  update members set user_id = null where id = p_src;
  update members set user_id = uid,
    phone = coalesce(d.phone, s.phone), email = coalesce(d.email, s.email), avatar_url = coalesce(d.avatar_url, s.avatar_url)
  where id = p_dst;
  delete from members where id = p_src;
  return p_dst;
end; $$;
grant execute on function merge_member(uuid, uuid) to authenticated;

-- 6. Keluar dari keluarga (untuk anggota yang salah bergabung). Bila ia satu-satunya anggota, keluarga ikut dihapus.
create or replace function leave_household()
returns void language plpgsql security definer set search_path = public as $$
declare m members%rowtype;
begin
  select * into m from members where user_id = auth.uid() order by created_at desc limit 1;
  if m.id is null then return; end if;
  if not exists (select 1 from members where household_id = m.household_id and id <> m.id) then
    delete from households where id = m.household_id;
    return;
  end if;
  if m.role = 'parent' and not exists (select 1 from members where household_id = m.household_id and role = 'parent' and id <> m.id and user_id is not null) then
    raise exception 'Kamu satu-satunya orang tua. Jadikan anggota lain orang tua dulu.';
  end if;
  update members set user_id = null where id = m.id;   -- profil tetap ada (data tidak hilang), akun dilepas
end; $$;
grant execute on function leave_household() to authenticated;

-- 7. Kode pribadi baru (bila kode lama tersebar / profil perlu dihubungkan ulang)
create or replace function regen_invite(p_member uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare hh uuid; c text;
begin
  select household_id into hh from members where id = p_member;
  if hh is null or not app_is_parent(hh) then raise exception 'Tidak diizinkan'; end if;
  c := encode(gen_random_bytes(5), 'hex');
  update members set invite_code = c where id = p_member;
  return c;
end; $$;
grant execute on function regen_invite(uuid) to authenticated;

-- 8. Realtime: perubahan anggota & permintaan bergabung langsung tampil di semua HP
do $$
declare t text;
begin
  foreach t in array array['members','join_requests','households'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- 9. Push ke orang tua saat ada permintaan bergabung (memakai Edge Function send-push)
drop trigger if exists trg_push on join_requests;
create trigger trg_push after insert on join_requests for each row execute function push_dispatch();


-- ===================== v0.17 =====================
-- =====================================================================
-- Home-space v0.17 — perbaikan hasil audit alur bergabung
-- Jalankan sekali di Supabase SQL Editor (setelah v0.16). Aman dijalankan ulang.
-- =====================================================================

-- Satu akun = satu keluarga. Sebelumnya akun yang sudah ada di keluarga A bisa
-- bergabung lagi ke keluarga B; app lalu memilih salah satunya secara acak.
create or replace function app_other_household(hh uuid) returns uuid
language sql security definer set search_path = public stable as $$
  select household_id from members where user_id = auth.uid() and household_id <> hh limit 1;
$$;

create or replace function join_household(code text, display text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v text := lower(regexp_replace(trim(code), '^(hsj1:|homespace:)', '', 'i')); hh uuid; mid uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login dulu'; end if;
  select id, household_id into mid, hh from members where invite_code = v and user_id is null limit 1;
  if mid is not null then
    if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then
      raise exception 'Akun ini sudah tergabung di keluarga tersebut sebagai anggota lain. Minta orang tua membuka profil itu lalu pilih "Gabungkan ke profil yang sudah disiapkan".';
    end if;
    if app_other_household(hh) is not null then
      raise exception 'Akun ini masih tergabung di keluarga lain. Buka Pengaturan → Keluar dari keluarga ini, lalu scan lagi.';
    end if;
    update members set user_id = auth.uid() where id = mid;
    update join_requests set status = 'approved', member_id = mid, decided_at = now() where household_id = hh and user_id = auth.uid() and status = 'pending';
    return hh;
  end if;
  select id into hh from households where invite_code = v;
  if hh is null then raise exception 'Kode tidak ditemukan'; end if;
  if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then return hh; end if;
  perform request_join(v, null, display);
  return null;
end; $$;
grant execute on function join_household(text, text) to authenticated;

create or replace function request_join(code text, p_member uuid default null, display text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v text := lower(regexp_replace(trim(code), '^(hsj1:|homespace:)', '', 'i')); hh uuid; rid uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login dulu'; end if;
  select id into hh from households where invite_code = v;
  if hh is null then raise exception 'Kode keluarga tidak ditemukan'; end if;
  if exists (select 1 from members where household_id = hh and user_id = auth.uid()) then raise exception 'Kamu sudah tergabung di keluarga ini'; end if;
  if app_other_household(hh) is not null then
    raise exception 'Akun ini masih tergabung di keluarga lain. Buka Pengaturan → Keluar dari keluarga ini dulu.';
  end if;
  if p_member is not null and not exists (select 1 from members where id = p_member and household_id = hh and user_id is null) then
    raise exception 'Profil itu sudah terhubung ke akun lain';
  end if;
  delete from join_requests where household_id = hh and user_id = auth.uid() and status = 'pending';
  insert into join_requests (household_id, user_id, display_name, email, member_id)
  values (hh, auth.uid(), nullif(trim(display), ''), coalesce(auth.jwt() ->> 'email', ''), p_member)
  returning id into rid;
  return rid;
end; $$;
grant execute on function request_join(text, uuid, text) to authenticated;

create or replace function approve_join(p_req uuid, p_member uuid default null, p_role text default 'guest')
returns uuid language plpgsql security definer set search_path = public as $$
declare r join_requests%rowtype; mid uuid;
begin
  select * into r from join_requests where id = p_req;
  if r.id is null or r.status <> 'pending' then raise exception 'Permintaan tidak ditemukan atau sudah diproses'; end if;
  if not app_is_parent(r.household_id) then raise exception 'Hanya orang tua yang bisa menyetujui'; end if;
  if exists (select 1 from members where household_id = r.household_id and user_id = r.user_id) then
    update join_requests set status = 'approved', decided_at = now(), decided_by = app_my_member_id(r.household_id) where id = p_req;
    return (select id from members where household_id = r.household_id and user_id = r.user_id);
  end if;
  if exists (select 1 from members where user_id = r.user_id and household_id <> r.household_id) then
    raise exception 'Akun ini masih tergabung di keluarga lain. Minta ia keluar dulu dari keluarga lamanya.';
  end if;
  if p_member is not null then
    update members set user_id = r.user_id where id = p_member and household_id = r.household_id and user_id is null returning id into mid;
    if mid is null then raise exception 'Profil itu sudah terhubung ke akun lain'; end if;
  else
    insert into members (household_id, user_id, display_name, role, email)
    values (r.household_id, r.user_id, coalesce(r.display_name, 'Anggota'), case when p_role in ('parent','child','guest') then p_role else 'guest' end, nullif(r.email, ''))
    returning id into mid;
  end if;
  update join_requests set status = 'approved', member_id = mid, decided_at = now(), decided_by = app_my_member_id(r.household_id) where id = p_req;
  return mid;
end; $$;
grant execute on function approve_join(uuid, uuid, text) to authenticated;

-- Keluar keluarga: token push HP ini ikut dihapus (sebelumnya HP yang sudah keluar masih menerima push keluarga)
create or replace function leave_household()
returns void language plpgsql security definer set search_path = public as $$
declare m members%rowtype;
begin
  select * into m from members where user_id = auth.uid() order by created_at limit 1;
  if m.id is null then return; end if;
  delete from push_tokens where member_id = m.id;
  if not exists (select 1 from members where household_id = m.household_id and id <> m.id) then
    delete from households where id = m.household_id;
    return;
  end if;
  if m.role = 'parent' and not exists (select 1 from members where household_id = m.household_id and role = 'parent' and id <> m.id and user_id is not null) then
    raise exception 'Kamu satu-satunya orang tua yang punya akun. Jadikan anggota lain orang tua dulu.';
  end if;
  update members set user_id = null where id = m.id;
end; $$;
grant execute on function leave_household() to authenticated;


-- ===================== v0.18 =====================
-- =====================================================================
-- Home-space v0.18 — Keuangan tertutup untuk anak, diagnosa push notification
-- Jalankan sekali di Supabase SQL Editor (setelah v0.17). Aman dijalankan ulang.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Anak tidak bisa membaca/mengubah data keuangan (juga di tingkat database,
--    bukan hanya menu yang disembunyikan).
-- ---------------------------------------------------------------------
create or replace function app_is_child(hh uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from members m where m.household_id = hh and m.user_id = auth.uid() and m.role = 'child');
$$;
create or replace function app_fin(hh uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select app_is_member(hh) and not app_is_child(hh);
$$;

-- dompet
drop policy if exists wl_select on wallets;
drop policy if exists wl_ins on wallets;
drop policy if exists wl_upd on wallets;
drop policy if exists wl_del on wallets;
create policy wl_select on wallets for select using (
  app_fin(household_id) and (is_private = false or owner_member_id = app_my_member_id(household_id) or app_is_parent(household_id)));
create policy wl_ins on wallets for insert with check (app_fin(household_id));
create policy wl_upd on wallets for update using (
  app_fin(household_id) and (is_private = false or owner_member_id = app_my_member_id(household_id) or app_is_parent(household_id)));
create policy wl_del on wallets for delete using (app_is_parent(household_id) or (app_fin(household_id) and owner_member_id = app_my_member_id(household_id)));

-- transaksi
drop policy if exists tx_sel on transactions;
drop policy if exists tx_ins on transactions;
drop policy if exists tx_upd on transactions;
drop policy if exists tx_del on transactions;
drop policy if exists transactions_all on transactions;
create policy tx_sel on transactions for select using (app_fin(household_id));
create policy tx_ins on transactions for insert with check (app_fin(household_id));
create policy tx_upd on transactions for update using (app_is_parent(household_id) or (app_fin(household_id) and member_id = app_my_member_id(household_id)));
create policy tx_del on transactions for delete using (app_is_parent(household_id) or (app_fin(household_id) and member_id = app_my_member_id(household_id)));

-- transfer antar dompet, aset/investasi, goals/tabungan, anggaran
drop policy if exists wt_all on wallet_transfers;
create policy wt_all on wallet_transfers for all using (app_fin(household_id)) with check (app_fin(household_id));
do $$
declare t text;
begin
  foreach t in array array['assets','goals','budgets'] loop
    execute format('drop policy if exists %1$s_all on %1$s', t);
    execute format('create policy %1$s_all on %1$s for all using (app_fin(household_id)) with check (app_fin(household_id))', t);
  end loop;
end $$;

-- kategori transaksi
drop policy if exists txc_sel on tx_categories;
drop policy if exists txc_ins on tx_categories;
create policy txc_sel on tx_categories for select using (app_fin(household_id));
create policy txc_ins on tx_categories for insert with check (app_fin(household_id));

-- tagihan & pengingat (tagihan, perpanjangan, servis)
drop policy if exists rm_sel on reminders;
drop policy if exists rm_ins on reminders;
drop policy if exists rm_upd on reminders;
drop policy if exists rm_del on reminders;
create policy rm_sel on reminders for select using (app_fin(household_id));
create policy rm_ins on reminders for insert with check (app_fin(household_id));
create policy rm_upd on reminders for update using (app_fin(household_id));
create policy rm_del on reminders for delete using (app_is_parent(household_id) or (app_fin(household_id) and created_by = app_my_member_id(household_id)));
drop policy if exists rl_sel on reminder_logs;
drop policy if exists rl_ins on reminder_logs;
drop policy if exists rl_del on reminder_logs;
create policy rl_sel on reminder_logs for select using (app_fin(household_id));
create policy rl_ins on reminder_logs for insert with check (app_fin(household_id));
create policy rl_del on reminder_logs for delete using (app_is_parent(household_id) or (app_fin(household_id) and member_id = app_my_member_id(household_id)));

-- ---------------------------------------------------------------------
-- 2. Catatan pengiriman push (ditulis Edge Function) untuk layar "Cek notifikasi"
-- ---------------------------------------------------------------------
create table if not exists push_log (
  id           bigint generated always as identity primary key,
  household_id uuid references households (id) on delete cascade,
  source       text,           -- tabel pemicu: chat_messages, notifications, …
  recipients   int default 0,  -- jumlah anggota tujuan
  tokens       int default 0,  -- jumlah HP terdaftar yang dituju
  sent         int default 0,  -- berhasil diterima Firebase
  error        text,
  created_at   timestamptz default now()
);
create index if not exists push_log_hh_idx on push_log (household_id, created_at desc);
alter table push_log enable row level security;
drop policy if exists pl_sel on push_log;
create policy pl_sel on push_log for select using (app_is_parent(household_id));

-- Trigger push: batas waktu lebih longgar (cold start Edge Function bisa > 5 detik)
create or replace function push_dispatch() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare c push_config%rowtype;
begin
  select * into c from push_config where id = 1;
  if c.url is null then return new; end if;
  perform net.http_post(
    url := c.url,
    body := jsonb_build_object('type', tg_op, 'table', tg_table_name, 'record', to_jsonb(new)),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', trim(c.secret)),
    timeout_milliseconds := 20000);
  return new;
exception when others then
  return new;   -- push tidak boleh menggagalkan simpan chat/pemberitahuan
end; $$;

-- ---------------------------------------------------------------------
-- 3. Ringkasan kesehatan push untuk anggota (detail error hanya untuk orang tua)
-- ---------------------------------------------------------------------
create or replace function push_health()
returns json language plpgsql security definer set search_path = public, extensions as $$
declare hh uuid; me uuid; cfg push_config%rowtype; net_rows json := '[]'::json; logs json := '[]'::json; par boolean;
begin
  select household_id, id into hh, me from members where user_id = auth.uid() order by created_at limit 1;
  if hh is null then return json_build_object('member', false); end if;
  par := app_is_parent(hh);
  select * into cfg from push_config where id = 1;
  if par then
    select coalesce(json_agg(x), '[]'::json) into logs from (
      select source, recipients, tokens, sent, error, created_at from push_log where household_id = hh order by created_at desc limit 8) x;
    begin
      execute $q$ select coalesce(json_agg(y), '[]'::json) from (
        select status_code, timed_out, left(coalesce(error_msg, ''), 160) as error_msg, left(coalesce(content::text, ''), 160) as content, created
        from net._http_response order by created desc limit 6) y $q$ into net_rows;
    exception when others then net_rows := '[]'::json;
    end;
  end if;
  return json_build_object(
    'member', true,
    'parent', par,
    'config_url', cfg.url is not null and cfg.url <> '',
    'config_host', substring(coalesce(cfg.url, '') from '^https?://([^/]+)'),
    'config_secret', cfg.secret is not null and length(trim(cfg.secret)) >= 8,
    'pg_net', exists (select 1 from pg_extension where extname = 'pg_net'),
    'trigger_chat', exists (select 1 from pg_trigger where tgname = 'trg_push' and tgrelid = 'public.chat_messages'::regclass),
    'my_tokens', (select count(*) from push_tokens where member_id = me),
    'family_tokens', (select coalesce(json_agg(json_build_object('member_id', m.id, 'n', (select count(*) from push_tokens t where t.member_id = m.id))), '[]'::json)
                      from members m where m.household_id = hh and m.user_id is not null),
    'logs', logs,
    'net', net_rows);
end; $$;
grant execute on function push_health() to authenticated;

-- ---------------------------------------------------------------------
-- 4. Daftarkan token push HP ini ke anggota yang sedang login.
--    Sebelumnya upsert biasa gagal diam-diam bila token yang sama pernah dipakai
--    akun lain di HP itu (RLS), sehingga push terkirim ke orang yang salah.
-- ---------------------------------------------------------------------
create or replace function register_push_token(p_token text, p_platform text default 'android')
returns void language plpgsql security definer set search_path = public as $$
declare hh uuid; me uuid;
begin
  select household_id, id into hh, me from members where user_id = auth.uid() order by created_at limit 1;
  if me is null or coalesce(p_token, '') = '' then return; end if;
  delete from push_tokens where token = p_token;
  insert into push_tokens (token, household_id, member_id, platform, updated_at) values (p_token, hh, me, coalesce(p_platform, 'android'), now());
end; $$;
grant execute on function register_push_token(text, text) to authenticated;

-- pemberitahuan uji dari layar "Cek notifikasi"
alter table notifications add column if not exists is_test boolean default false;
-- semua anggota boleh mengirim tes ke dirinya sendiri (bukan ke orang lain)
drop policy if exists nt_ins on notifications;
create policy nt_ins on notifications for insert with check (
  sender_id = app_my_member_id(household_id)
  and (app_is_parent(household_id) or (is_test and target_ids = array[app_my_member_id(household_id)])));


-- ===================== v0.19 =====================
-- ============================================================================
-- Home-space v0.19 — Perlindungan uninstall di HP anak
-- Jalankan SEKALI di Supabase → SQL Editor (aman diulang).
--  • Kode orang tua (berganti tiap 30 detik / QR) atau PIN tetap untuk membuka kunci
--  • Orang tua bisa mematikan perlindungan per anak & memberi izin 15 menit dari jauh
--  • Upaya menghapus / mematikan Home-space dikabarkan ke orang tua
-- ============================================================================
create extension if not exists pgcrypto with schema extensions;

alter table family_secrets   add column if not exists unlock_key     text;
alter table family_secrets   add column if not exists unlock_pin_sha text;
alter table control_settings add column if not exists uninstall_protect boolean default true;

alter table device_commands drop constraint if exists device_commands_kind_check;
alter table device_commands add constraint device_commands_kind_check check (kind in ('sound','apps','sync','unprotect'));

-- Info kode untuk orang tua (dipakai membuat kode 6 digit & QR di HP orang tua)
create or replace function unlock_info(hh uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare fs family_secrets%rowtype;
begin
  if not app_is_parent(hh) then raise exception 'Hanya orang tua'; end if;
  insert into family_secrets (household_id) values (hh) on conflict (household_id) do nothing;
  update family_secrets set unlock_key = encode(gen_random_bytes(20), 'hex') where household_id = hh and unlock_key is null;
  select * into fs from family_secrets where household_id = hh;
  return jsonb_build_object('key', fs.unlock_key, 'has_pin', fs.unlock_pin_sha is not null);
end; $$;

-- PIN tetap (4–8 digit). Kosong = hapus PIN. Disimpan sebagai sha256(kunci:PIN).
create or replace function set_unlock_pin(hh uuid, pin text)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare k text;
begin
  if not app_is_parent(hh) then raise exception 'Hanya orang tua'; end if;
  perform unlock_info(hh);
  select unlock_key into k from family_secrets where household_id = hh;
  if pin is null or pin = '' then
    update family_secrets set unlock_pin_sha = null, updated_at = now() where household_id = hh;
  elsif pin !~ '^[0-9]{4,8}$' then
    raise exception 'PIN harus 4–8 angka';
  else
    update family_secrets set unlock_pin_sha = encode(digest(k || ':' || pin, 'sha256'), 'hex'), updated_at = now() where household_id = hh;
  end if;
end; $$;

-- Ganti kunci (bila kode/QR pernah difoto orang lain). PIN tetap ikut terhapus.
create or replace function reset_unlock(hh uuid)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not app_is_parent(hh) then raise exception 'Hanya orang tua'; end if;
  insert into family_secrets (household_id) values (hh) on conflict (household_id) do nothing;
  update family_secrets set unlock_key = encode(gen_random_bytes(20), 'hex'), unlock_pin_sha = null, updated_at = now() where household_id = hh;
end; $$;

revoke all on function unlock_info(uuid) from public, anon;
revoke all on function set_unlock_pin(uuid, text) from public, anon;
revoke all on function reset_unlock(uuid) from public, anon;
grant execute on function unlock_info(uuid) to authenticated;
grant execute on function set_unlock_pin(uuid, text) to authenticated;
grant execute on function reset_unlock(uuid) to authenticated;

-- Sinkron HP anak (v0.19): + kunci kode orang tua, + kabar upaya uninstall
create or replace function device_sync(p_device uuid, p_secret uuid, p_status jsonb, p_usage jsonb, p_apps jsonb, p_loc jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare dv devices%rowtype; st jsonb; rl jsonb; cmds jsonb; pl record; dist float8; ins boolean; was boolean; la float8; lo float8; acc float8;
  fs family_secrets%rowtype; ev record; who text; parents uuid[]; msg text; np jsonb;
begin
  select d.* into dv from devices d join device_secrets s on s.device_id = d.id where d.id = p_device and s.secret = p_secret;
  if dv.id is null then return jsonb_build_object('error', 'unpaired'); end if;

  -- v0.19 Perlindungan uninstall: kabari orang tua bila ada upaya menghapus / mematikan Home-space
  select coalesce(nullif(m.nickname, ''), m.display_name, 'Anak') into who from members m where m.id = dv.member_id;
  select coalesce(array_agg(m.id), '{}') into parents from members m where m.household_id = dv.household_id and m.role = 'parent';
  np := p_status->'perms';
  msg := null;
  if np is not null and (dv.perms->>'accessibility') = 'true' and (np->>'accessibility') = 'false' then
    msg := 'Layanan Kontrol Orang Tua di HP ' || who || ' dimatikan.';
  elsif np is not null and (dv.perms->>'admin') = 'true' and (np->>'admin') = 'false' then
    msg := 'Perlindungan uninstall di HP ' || who || ' dinonaktifkan.';
  end if;
  if msg is not null and array_length(parents, 1) > 0 then
    insert into notifications (household_id, sender_id, title, body, target_ids, view)
    values (dv.household_id, dv.member_id, '⚠️ Kontrol orang tua', msg, parents, 'kontrol');
  end if;
  if jsonb_typeof(p_status->'events') = 'array' and array_length(parents, 1) > 0 then
    for ev in
      select e->>'kind' as kind, count(*) as n, max(e->>'info') as info, bool_or(coalesce(e->>'info', '') = 'code') as bycode
      from jsonb_array_elements(p_status->'events') e group by e->>'kind'
    loop
      msg := case ev.kind
        when 'uninstall_attempt'       then who || ' mencoba menghapus / mematikan Home-space' || coalesce(' (' || nullif(ev.info, '') || ')', '') || '. Layar sudah ditutup.'
        when 'admin_disable_requested' then who || ' membuka layar untuk menonaktifkan perlindungan uninstall.'
        when 'admin_disabled'          then 'Perlindungan uninstall di HP ' || who || ' dinonaktifkan.'
        when 'admin_enabled'           then 'Perlindungan uninstall di HP ' || who || ' aktif ✓'
        when 'protect_unlocked'        then case when ev.bycode then 'HP ' || who || ' dibuka 15 menit dengan kode orang tua.' end
        when 'unlock_failed'           then who || ' memasukkan kode orang tua yang salah' || case when ev.n > 1 then ' (' || ev.n || '×)' else '' end || '.'
        else null end;
      if msg is not null then
        insert into notifications (household_id, sender_id, title, body, target_ids, view)
        values (dv.household_id, dv.member_id, '🔐 Perlindungan aplikasi', msg, parents, 'kontrol');
      end if;
    end loop;
  end if;

  update devices set last_seen = now(),
    battery     = coalesce((p_status->>'battery')::int, battery),
    charging    = coalesce((p_status->>'charging')::boolean, charging),
    perms       = coalesce(p_status->'perms', perms),
    app_version = coalesce(p_status->>'app_version', app_version),
    model       = coalesce(p_status->>'model', model),
    android     = coalesce(p_status->>'android', android)
  where id = dv.id;

  if p_usage is not null and jsonb_typeof(p_usage) = 'array' then
    insert into device_usage (device_id, household_id, member_id, day, total_min, apps, updated_at)
    select dv.id, dv.household_id, dv.member_id, (u->>'day')::date, coalesce((u->>'total_min')::int, 0), coalesce(u->'apps', '[]'::jsonb), now()
    from jsonb_array_elements(p_usage) u
    on conflict (device_id, day) do update set total_min = excluded.total_min, apps = excluded.apps, updated_at = now();
  end if;

  if p_apps is not null and jsonb_typeof(p_apps) = 'array' then
    delete from device_apps where device_id = dv.id;
    insert into device_apps (device_id, household_id, pkg, label, icon)
    select dv.id, dv.household_id, a->>'pkg', a->>'label', a->>'icon' from jsonb_array_elements(p_apps) a
    where a->>'pkg' is not null
    on conflict do nothing;
  end if;

  if p_loc is not null and jsonb_typeof(p_loc) = 'object' and (p_loc->>'lat') is not null then
    la := (p_loc->>'lat')::float8; lo := (p_loc->>'lng')::float8; acc := coalesce((p_loc->>'acc')::float8, 0);
    update devices set last_lat = la, last_lng = lo, last_loc_at = now() where id = dv.id;
    if not exists (select 1 from location_pings where member_id = dv.member_id and created_at > now() - interval '15 minutes') then
      insert into location_pings (household_id, member_id, lat, lng, accuracy) values (dv.household_id, dv.member_id, la, lo, acc);
    end if;
    for pl in select * from family_places where household_id = dv.household_id loop
      dist := 6371000 * 2 * asin(sqrt(power(sin(radians((la - pl.lat) / 2)), 2)
              + cos(radians(pl.lat)) * cos(radians(la)) * power(sin(radians((lo - pl.lng) / 2)), 2)));
      ins := dist <= greatest(pl.radius_m, 50) + least(acc, 200) * 0.5;
      was := null;
      select inside into was from place_state where member_id = dv.member_id and place_id = pl.id;
      if not found then
        insert into place_state (member_id, place_id, inside) values (dv.member_id, pl.id, ins);
      elsif was is distinct from ins then
        update place_state set inside = ins where member_id = dv.member_id and place_id = pl.id;
        insert into place_events (household_id, member_id, place_id, kind)
        values (dv.household_id, dv.member_id, pl.id, case when ins then 'arrive' else 'leave' end);
      end if;
    end loop;
  end if;

  select to_jsonb(c) into st from control_settings c where c.member_id = dv.member_id;
  select coalesce(jsonb_agg(jsonb_build_object('pkg', r.pkg, 'label', r.label, 'mode', r.mode, 'minutes', r.minutes, 'warn_min', coalesce(r.warn_min, 0), 'warn_msg', r.warn_msg)), '[]'::jsonb)
    into rl from app_rules r where r.member_id = dv.member_id;
  with x as (
    update device_commands set delivered_at = now()
    where device_id = dv.id and delivered_at is null and created_at > now() - interval '1 day'
    returning id, kind)
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind)), '[]'::jsonb) into cmds from x;

  -- Kunci untuk memeriksa kode orang tua secara offline di HP anak
  insert into family_secrets (household_id) values (dv.household_id) on conflict (household_id) do nothing;
  update family_secrets set unlock_key = encode(gen_random_bytes(20), 'hex')
   where household_id = dv.household_id and unlock_key is null;
  select * into fs from family_secrets where household_id = dv.household_id;

  return jsonb_build_object('settings', coalesce(st, '{}'::jsonb), 'rules', rl, 'commands', cmds, 'server_time', now(),
    'unlock', jsonb_build_object('key', fs.unlock_key, 'pin', fs.unlock_pin_sha));
end; $$;
grant execute on function device_sync(uuid, uuid, jsonb, jsonb, jsonb, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';

-- Anak tidak bisa "keluar dari keluarga" selama perlindungan aktif (minta orang tua melepasnya)
create or replace function leave_household()
returns void language plpgsql security definer set search_path = public as $$
declare m members%rowtype;
begin
  select * into m from members where user_id = auth.uid() order by created_at limit 1;
  if m.id is null then return; end if;
  if m.role = 'child' and coalesce((select uninstall_protect from control_settings where member_id = m.id), true)
     and exists (select 1 from devices where member_id = m.id) then
    raise exception 'Perlindungan aplikasi aktif. Minta orang tua mematikannya dulu di Kontrol → Perlindungan aplikasi.';
  end if;
  delete from push_tokens where member_id = m.id;
  if not exists (select 1 from members where household_id = m.household_id and id <> m.id) then
    delete from households where id = m.household_id;
    return;
  end if;
  if m.role = 'parent' and not exists (select 1 from members where household_id = m.household_id and role = 'parent' and id <> m.id and user_id is not null) then
    raise exception 'Kamu satu-satunya orang tua yang punya akun. Jadikan anggota lain orang tua dulu.';
  end if;
  update members set user_id = null where id = m.id;
end; $$;
grant execute on function leave_household() to authenticated;

notify pgrst, 'reload schema';
