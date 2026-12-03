-- Jalankan sekali di Supabase SQL Editor (aman diulang)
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
