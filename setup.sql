-- Advent Together: database setup for Supabase (project: advent).
-- Paste this whole file into Supabase > SQL Editor > New query, then press Run.
-- Activities belong to a year, so each December people join that year's activities afresh;
-- earlier years stay in the tables as history.

create table if not exists activities (
  id text primary key,
  title text not null check (char_length(title) between 1 and 60),
  descr text check (char_length(descr) <= 160),
  kind text not null default 'tick' check (kind in ('tick','run')),
  pattern text default 'Day {n}',
  noun text default 'days',
  distance numeric default 5,
  unit text default 'km',
  ord int default 0,
  distances jsonb,  -- optional per-day distances, day 1 first
  year int not null default 2026,
  created_at timestamptz default now()
);
create index if not exists activities_year_idx on activities(year);

create table if not exists people (
  id text primary key check (char_length(id) between 8 and 40),
  name text not null check (char_length(name) between 1 and 40),
  created_at timestamptz default now()
);

create table if not exists participation (
  person_id text references people(id) on delete cascade,
  activity_id text references activities(id) on delete cascade,
  joined boolean not null default true,
  days jsonb not null default '{}'::jsonb,
  updated_at timestamptz default now(),
  primary key (person_id, activity_id)
);

create table if not exists settings (key text primary key, value text not null);
insert into settings(key, value) values ('admin_pin', 'change-me')  -- CHANGE ME: your organiser PIN (keep your real PIN out of this public repo)
on conflict (key) do update set value = excluded.value;

alter table activities enable row level security;
alter table people enable row level security;
alter table participation enable row level security;
alter table settings enable row level security;  -- no policies: nobody can read the PIN

drop policy if exists "read activities" on activities;
create policy "read activities" on activities for select using (true);

drop policy if exists "read people" on people;
drop policy if exists "add people" on people;
drop policy if exists "rename people" on people;
create policy "read people" on people for select using (true);
create policy "add people" on people for insert with check (true);
create policy "rename people" on people for update using (true) with check (true);

drop policy if exists "read participation" on participation;
drop policy if exists "add participation" on participation;
drop policy if exists "change participation" on participation;
create policy "read participation" on participation for select using (true);
create policy "add participation" on participation for insert with check (true);
create policy "change participation" on participation for update using (true) with check (true);

-- Table access for the website (newer Supabase projects don't grant this automatically).
grant usage on schema public to anon;
grant select on activities, people, participation to anon;
grant insert, update on people, participation to anon;
revoke all on settings from anon;

-- Organiser-only actions, checked against the PIN.
create or replace function admin_check(pin text) returns boolean
language sql security definer set search_path = public as $$
  select exists(select 1 from settings where key = 'admin_pin' and value = pin);
$$;

create or replace function admin_save_activity(pin text, a jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  insert into activities(id, title, descr, kind, pattern, noun, distance, unit, ord, distances, year)
  values (a->>'id', a->>'title', a->>'descr', coalesce(a->>'kind','tick'), a->>'pattern', a->>'noun',
          nullif(a->>'distance','')::numeric, a->>'unit', coalesce((a->>'ord')::int, 0), a->'distances',
          coalesce((a->>'year')::int, extract(year from now())::int))
  on conflict (id) do update set title = excluded.title, descr = excluded.descr, kind = excluded.kind,
    pattern = excluded.pattern, noun = excluded.noun, distance = excluded.distance, unit = excluded.unit, ord = excluded.ord, distances = excluded.distances, year = excluded.year;
end $$;

create or replace function admin_delete_activity(pin text, aid text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  delete from activities where id = aid;
end $$;

create or replace function admin_delete_person(pin text, pid text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  delete from people where id = pid;
end $$;

grant execute on function admin_check(text) to anon;
grant execute on function admin_save_activity(text, jsonb) to anon;
grant execute on function admin_delete_activity(text, text) to anon;
grant execute on function admin_delete_person(text, text) to anon;

-- Starter activities for 2026 (you can edit or delete these on the site).
insert into activities(id, title, descr, kind, pattern, noun, distance, unit, ord, distances, year) values
  ('luke_2026', 'Read Luke', 'One chapter of Luke a day, finishing the book on Christmas Eve.', 'tick', 'Luke {n}', 'chapters', null, null, 1, null, 2026),
  ('run_2026', 'Daily run', '100 km over advent, with longer runs on Sundays.', 'run', null, null, 2, 'km', 2,
   '[3,2,6,2,4,8,2,3,2,7,2,3,10,2,3,2,7,2,4,12,2,3,2,7]'::jsonb, 2026)
on conflict (id) do nothing;
