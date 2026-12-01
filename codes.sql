-- Advent Together: personal codes update.
-- Paste into Supabase > SQL Editor > New query and press Run. Safe to run more than once.
-- After this, people can only tick their own days with their 4-digit code (the organiser PIN can still edit anyone).

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

alter table people add column if not exists code_hash text;

-- The website may read names but never the codes, and all changes now go through the functions below.
revoke all on people from anon;
grant select (id, name, created_at) on people to anon;
revoke insert, update, delete on participation from anon;
grant select on participation to anon;

create or replace function code_ok(pid text, pcode text) returns boolean
language sql security definer set search_path = public, extensions as $$
  select exists(select 1 from people where id = pid and code_hash is not null and code_hash = crypt(pcode, code_hash));
$$;
revoke execute on function code_ok(text, text) from public, anon;

-- Join (or rename) yourself. A person with no code yet gets this code.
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
    perform pg_sleep(1);
    raise exception 'wrong code';
  end if;
end $$;

-- Sign in on another device with your name and code. Returns your id.
-- Someone with no code yet (added by the organiser) claims their name with the code they type.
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

-- Save your own progress on one activity.
create or replace function save_days(pid text, pcode text, aid text, pjoined boolean, pdays jsonb) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not code_ok(pid, pcode) then perform pg_sleep(1); raise exception 'wrong code'; end if;
  insert into participation(person_id, activity_id, joined, days, updated_at)
  values (pid, aid, pjoined, coalesce(pdays, '{}'::jsonb), now())
  on conflict (person_id, activity_id) do update set joined = excluded.joined, days = excluded.days, updated_at = now();
end $$;

-- Organiser versions, checked against the organiser PIN.
create or replace function admin_save_days(pin text, pid text, aid text, pjoined boolean, pdays jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  insert into participation(person_id, activity_id, joined, days, updated_at)
  values (pid, aid, pjoined, coalesce(pdays, '{}'::jsonb), now())
  on conflict (person_id, activity_id) do update set joined = excluded.joined, days = excluded.days, updated_at = now();
end $$;

create or replace function admin_add_person(pin text, pid text, pname text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  insert into people(id, name) values (pid, btrim(pname)) on conflict (id) do nothing;
end $$;

create or replace function admin_reset_code(pin text, pid text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not admin_check(pin) then raise exception 'wrong pin'; end if;
  update people set code_hash = null where id = pid;
end $$;

grant execute on function person_join(text, text, text) to anon;
grant execute on function person_signin(text, text) to anon;
grant execute on function save_days(text, text, text, boolean, jsonb) to anon;
grant execute on function admin_save_days(text, text, text, boolean, jsonb) to anon;
grant execute on function admin_add_person(text, text, text) to anon;
grant execute on function admin_reset_code(text, text) to anon;
