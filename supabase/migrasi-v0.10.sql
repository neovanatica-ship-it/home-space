-- Jalankan sekali di Supabase SQL Editor (aman diulang)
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
