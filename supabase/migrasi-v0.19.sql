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
