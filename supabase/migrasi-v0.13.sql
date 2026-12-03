-- =====================================================================
-- Home-space v0.13 — Goals terhubung ke Keuangan (tabungan keluarga)
-- Jalankan sekali di Supabase SQL Editor. Aman dijalankan ulang.
-- =====================================================================
alter table goals add column if not exists emoji text;
alter table goals add column if not exists monthly_plan bigint default 0;   -- rencana setoran per bulan
alter table goals add column if not exists wallet_id uuid references wallets (id) on delete set null;  -- dompet sumber bawaan
alter table transactions add column if not exists goal_id uuid references goals (id) on delete set null;
create index if not exists transactions_goal_idx on transactions (goal_id) where goal_id is not null;

