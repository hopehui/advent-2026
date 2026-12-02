-- Advent 2026: database setup for Supabase.
-- Paste this whole file into Supabase > SQL Editor > New query and press Run.
-- Safe to run again: it never deletes anyone's progress.

-- ============================================================
-- 1. Tables
-- ============================================================

-- Challenges. Each belongs to a year, so every December people join afresh
-- and earlier years stay as history.
create table if not exists activities (
  id text primary key,
  title text not null check (char_length(title) between 1 and 60),
  descr text check (char_length(descr) <= 160),
  kind text not null default 'tick' check (kind in ('tick','run')),  -- 'run' = optional days with distances
  pattern text default 'Day {n}',  -- label for each day, {n} = day number
  noun text default 'days',        -- what the group total counts, e.g. 'chapters'
  distance numeric default 5,      -- run: distance every day...
  unit text default 'km',
  distances jsonb,                 -- ...or 24 values, one per day
  ord int default 0,               -- order on the page
  year int not null default 2026,
  created_at timestamptz default now()
);
alter table activities add column if not exists distances jsonb;
alter table activities add column if not exists year int not null default 2026;
create index if not exists activities_year_idx on activities(year);

-- People in the group. code_hash is their 4-digit code, stored scrambled.
create table if not exists people (
  id text primary key check (char_length(id) between 8 and 40),
  name text not null check (char_length(name) between 1 and 40),
  code_hash text,
  created_at timestamptz default now()
);
alter table people add column if not exists code_hash text;

-- Who has joined which challenge, and which days they've ticked.
create table if not exists participation (
  person_id text references people(id) on delete cascade,
  activity_id text references activities(id) on delete cascade,
  joined boolean not null default true,
  days jsonb not null default '{}'::jsonb,  -- e.g. {"1": true, "3": true}
  updated_at timestamptz default now(),
  primary key (person_id, activity_id)
);

-- ============================================================
-- 2. Organiser PIN
-- ============================================================
-- Unlocks adding/editing challenges and editing anyone's progress on the site.
create table if not exists settings (key text primary key, value text not null);
insert into settings(key, value) values ('admin_pin', 'change-me')  -- CHANGE ME: your organiser PIN (keep the real one out of this public repo)
on conflict (key) do update set value = excluded.value;

-- ============================================================
-- 3. Access: what the website can do
-- ============================================================
-- The website uses the public "anon" key. It can READ challenges, names and
-- progress, but can never read codes or the PIN, and cannot write to any table
-- directly. Every change goes through the functions in sections 4 and 5,
-- which check a person's code or the organiser PIN first.

alter table activities enable row level security;
alter table people enable row level security;
alter table participation enable row level security;
alter table settings enable row level security;  -- no policy: unreadable

drop policy if exists "read activities" on activities;
drop policy if exists "read people" on people;
drop policy if exists "read participation" on participation;
create policy "read activities" on activities for select using (true);
create policy "read people" on people for select using (true);
create policy "read participation" on participation for select using (true);

-- Old direct-write policies from earlier versions (no longer used).
drop policy if exists "add people" on people;
drop policy if exists "rename people" on people;
drop policy if exists "add participation" on participation;
drop policy if exists "change participation" on participation;

grant usage on schema public to anon;
revoke all on activities, people, participation, settings from anon;
grant select on activities, participation to anon;
grant select (id, name, created_at) on people to anon;  -- names only, never code_hash

-- ============================================================
-- 4. Personal codes: each person ticks only their own days
-- ============================================================
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- True if pcode is this person's code. Internal helper, not callable by the site.
create or replace function code_ok(pid text, pcode text) returns boolean
language sql security definer set search_path = public, extensions as $$
  select exists(select 1 from people where id = pid and code_hash is not null and code_hash = crypt(pcode, code_hash));
$$;
revoke execute on function code_ok(text, text) from public, anon;

-- Join or rename yourself. Someone without a code yet gets this one.
create or replace function person_join(pid text, pname text, pcode text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare h text;
begin
  if pcode !~ '^[0-9]{4}$' then raise exception 'code must be 4 digits'; end if;
  pname := btrim(pname);
  select code_hash into h from people where id = pid;
  if not found then
    insert into people(id, name, code_hash) values (pid, pname, crypt(pcode, gen_salt('bf')));
  elsif h is null then
    update people set name = pname, code_hash = crypt(pcode, gen_salt('bf')) where id = pid;
  elsif h = crypt(pcode, h) then
    update people set name = pname where id = pid;
  else
    perform pg_sleep(1);  -- slows down guessing
    raise exception 'wrong code';
  end if;
end $$;

-- Sign in on another device with name + code; returns your id.
-- If that name has no code yet (e.g. added by the organiser), the code typed becomes theirs.
create or replace function person_signin(pname text, pcode text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare pid text;
begin
  if pcode !~ '^[0-9]{4}$' then raise exception 'code must be 4 digits'; end if;
  select id into pid from people
    where lower(btrim(name)) = lower(btrim(pname)) and code_hash is not null and code_hash = crypt(pcode, code_hash)
    limit 1;
  if pid is not null then return pid; end if;
  select id into pid from people
    where lower(btrim(name)) = lower(btrim(pname)) and code_hash is null
    order by created_at limit 1;
  if pid is not null then
    update people set code_hash = crypt(pcode, gen_salt('bf')) where id = pid;
    return pid;
  end if;
  perform pg_sleep(1);
  raise exception 'wrong code';
end $$;

-- Save your own progress on one challenge (join/leave and ticked days).
create or replace function save_days(pid text, pcode text, aid text, pjoined boolean, pdays jsonb) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not code_ok(pid, pcode) then perform pg_sleep(1); raise exception 'wrong code'; end if;
  insert into participation(person_id, activity_id, joined, days, updated_at)
  values (pid, aid, pjoined, coalesce(pdays, '{}'::jsonb), now())
  on conflict (person_id, activity_id) do update set joined = excluded.joined, days = excluded.days, updated_at = now();
end $$;

-- ============================================================
-- 5. Organiser actions (need the organiser PIN)
-- ============================================================
create or replace function admin_check(pin text) returns boolean
language sql security definer set search_path = public as $$
  select exists(select 1 from settings where key = 'admin_pin' and value = pin);
$$;

-- Add or edit a challenge.
create or replace function admin_save_activity(pin text, a jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  insert into activities(id, title, descr, kind, pattern, noun, distance, unit, ord, distances, year)
  values (a->>'id', a->>'title', a->>'descr', coalesce(a->>'kind','tick'), a->>'pattern', a->>'noun',
          nullif(a->>'distance','')::numeric, a->>'unit', coalesce((a->>'ord')::int, 0), a->'distances',
          coalesce((a->>'year')::int, extract(year from now())::int))
  on conflict (id) do update set title = excluded.title, descr = excluded.descr, kind = excluded.kind,
    pattern = excluded.pattern, noun = excluded.noun, distance = excluded.distance, unit = excluded.unit,
    ord = excluded.ord, distances = excluded.distances, year = excluded.year;
end $$;

-- Delete a challenge (and everyone's progress on it).
create or replace function admin_delete_activity(pin text, aid text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  delete from activities where id = aid;
end $$;

-- Add someone by name (they set their own code when they first sign in).
create or replace function admin_add_person(pin text, pid text, pname text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  insert into people(id, name) values (pid, btrim(pname)) on conflict (id) do nothing;
end $$;

-- Tick or untick days for anyone.
create or replace function admin_save_days(pin text, pid text, aid text, pjoined boolean, pdays jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  insert into participation(person_id, activity_id, joined, days, updated_at)
  values (pid, aid, pjoined, coalesce(pdays, '{}'::jsonb), now())
  on conflict (person_id, activity_id) do update set joined = excluded.joined, days = excluded.days, updated_at = now();
end $$;

-- Clear a forgotten code, so the person can choose a new one at sign-in.
create or replace function admin_reset_code(pin text, pid text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  update people set code_hash = null where id = pid;
end $$;

-- Remove a person completely.
create or replace function admin_delete_person(pin text, pid text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  delete from people where id = pid;
end $$;

-- Functions the website may call.
grant execute on function person_join(text, text, text) to anon;
grant execute on function person_signin(text, text) to anon;
grant execute on function save_days(text, text, text, boolean, jsonb) to anon;
grant execute on function admin_check(text) to anon;
grant execute on function admin_save_activity(text, jsonb) to anon;
grant execute on function admin_delete_activity(text, text) to anon;
grant execute on function admin_add_person(text, text, text) to anon;
grant execute on function admin_save_days(text, text, text, boolean, jsonb) to anon;
grant execute on function admin_reset_code(text, text) to anon;
grant execute on function admin_delete_person(text, text) to anon;

-- ============================================================
-- 6. Starter challenges for 2026 (edit or delete them on the site)
-- ============================================================
insert into activities(id, title, descr, kind, pattern, noun, distance, unit, ord, distances, year) values
  ('luke_2026', 'Read Luke', 'One chapter of Luke a day, finishing the book on Christmas Eve.', 'tick', 'Luke {n}', 'chapters', null, null, 1, null, 2026),
  ('run_2026', 'Daily run', 'Run when you can, as far as you like. The daily guides add up to 100 km over advent.', 'run', null, null, 2, 'km', 2,
   '[3,2,6,2,4,8,2,3,2,7,2,3,10,2,3,2,7,2,4,12,2,3,2,7]'::jsonb, 2026)
on conflict (id) do nothing;
