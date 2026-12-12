-- One-time public username for the integrated MrBet member area.
alter table public.club_profiles
  add column if not exists username_locked boolean not null default false;

-- Preserve existing chosen names as immutable; generic placeholder names remain claimable.
update public.club_profiles
set username_locked = true
where lower(trim(display_name)) <> 'mrbet member';

create unique index if not exists club_profiles_username_unique
  on public.club_profiles (lower(trim(display_name)))
  where username_locked = true;

create or replace function public.club_profiles_enforce_username_lock()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  if old.username_locked and (
    new.username_locked is distinct from true
    or new.display_name is distinct from old.display_name
  ) then
    raise exception 'Username ist dauerhaft festgelegt und kann nicht geändert werden.';
  end if;
  return new;
end;
$$;

drop trigger if exists club_profiles_username_lock on public.club_profiles;
create trigger club_profiles_username_lock
before update on public.club_profiles
for each row execute function public.club_profiles_enforce_username_lock();

create or replace function public.club_set_username(p_username text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  uid uuid := auth.uid();
  clean_name text := btrim(coalesce(p_username, ''));
  saved_name text;
begin
  if uid is null then
    raise exception 'Bitte melde dich zuerst an.';
  end if;
  if clean_name !~ '^[A-Za-z0-9_]{3,20}$' then
    raise exception 'Username: 3–20 Zeichen, nur Buchstaben, Zahlen und Unterstrich.';
  end if;

  insert into public.club_profiles(user_id, display_name, username_locked)
  values(uid, clean_name, true)
  on conflict(user_id) do update
    set display_name = excluded.display_name,
        username_locked = true,
        updated_at = now()
    where public.club_profiles.username_locked = false
  returning display_name into saved_name;

  if saved_name is null then
    raise exception 'Dein Username wurde bereits endgültig festgelegt.';
  end if;

  return jsonb_build_object('display_name', saved_name, 'username_locked', true);
exception
  when unique_violation then
    raise exception 'Dieser Username ist bereits vergeben. Bitte wähle einen anderen.';
end;
$$;

-- Clients may read public leaderboard names but cannot write profile rows directly.
drop policy if exists "users update own club profile" on public.club_profiles;
revoke insert, update, delete on public.club_profiles from anon, authenticated;
grant select on public.club_profiles to authenticated;

revoke all on function public.club_set_username(text) from public, anon;
grant execute on function public.club_set_username(text) to authenticated;
revoke all on function public.club_admin_set_display_name(text) from public, anon, authenticated;
