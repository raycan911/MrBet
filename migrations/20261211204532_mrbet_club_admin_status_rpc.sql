create or replace function public.club_is_admin()
returns boolean language sql stable security definer set search_path=pg_catalog,public,private
as $$ select private.is_club_admin() $$;
revoke all on function public.club_is_admin() from public,anon;
grant execute on function public.club_is_admin() to authenticated;
