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
