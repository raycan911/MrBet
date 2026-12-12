-- Monthly MrBet Tipster: full-slip scoring, monthly champion and Hall of Fame.
-- A slip only scores when every pick is correct. Voided legs therefore yield zero points.

create or replace function public.club_submit_prediction_slip(p_picks jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public
as $$
declare uid uuid:=auth.uid(); d date:=(now() at time zone 'Europe/Berlin')::date;
  n integer; item jsonb; f public.club_prediction_fixtures%rowtype; new_slip uuid;
begin
 if uid is null then raise exception 'authentication required'; end if;
 if jsonb_typeof(p_picks)<>'array' then raise exception 'invalid picks'; end if;
 n:=jsonb_array_length(p_picks);
 if n<1 or n>5 then raise exception 'Bitte wähle 1 bis 5 Spiele.'; end if;
 insert into public.club_wallets(user_id) values(uid) on conflict do nothing;
 insert into public.club_profiles(user_id) values(uid) on conflict do nothing;
 insert into public.club_prediction_slips(user_id,slip_date) values(uid,d) returning id into new_slip;
 for item in select value from jsonb_array_elements(p_picks) loop
   if not (item ? 'fixture_id' and item ? 'selection') then raise exception 'invalid pick'; end if;
   if item->>'selection' not in ('home','draw','away') then raise exception 'invalid selection'; end if;
   select * into f from public.club_prediction_fixtures where fixture_id=(item->>'fixture_id')::bigint for share;
   if not found or f.match_date<>d or f.status<>'NS' or f.kickoff<=now() then
     raise exception 'Ein Spiel hat bereits begonnen oder ist nicht mehr verfügbar.';
   end if;
   insert into public.club_prediction_picks(slip_id,fixture_id,selection)
   values(new_slip,f.fixture_id,item->>'selection');
 end loop;
 return jsonb_build_object('submitted',true,'slip_id',new_slip,'slip_date',d,'pick_count',n);
exception when unique_violation then
 raise exception 'Du hast heute bereits einen Tippschein abgegeben.';
end $$;

drop function if exists public.club_get_prediction_leaderboard(text);
create function public.club_get_prediction_leaderboard(p_period text default 'all')
returns table(rank bigint,display_name text,points bigint,slips bigint,correct_picks bigint,successful_slips bigint)
language sql stable security definer set search_path=pg_catalog,public
as $$
 with scores as (
  select s.user_id,sum(s.points)::bigint points,count(*)::bigint slips,
    sum(s.correct_picks)::bigint correct_picks,
    count(*) filter (where s.points>0)::bigint successful_slips
  from public.club_prediction_slips s
  where s.status='settled'
   and (p_period='all' or (p_period='month' and s.slip_date>=date_trunc('month',(now() at time zone 'Europe/Berlin'))::date))
  group by s.user_id
 ), ranked as (
  select rank() over(order by sc.points desc,sc.successful_slips desc) rank,
    coalesce(p.display_name,'MrBet Member') display_name,
    sc.points,sc.slips,sc.correct_picks,sc.successful_slips
  from scores sc left join public.club_profiles p on p.user_id=sc.user_id
 )
 select * from ranked order by rank,display_name limit 100
$$;

create or replace function public.club_get_prediction_hall_of_fame()
returns table(month_start date,display_name text,points bigint,successful_slips bigint)
language sql stable security definer set search_path=pg_catalog,public
as $$
 with monthly as (
  select date_trunc('month',s.slip_date)::date month_start,s.user_id,
    sum(s.points)::bigint points,count(*) filter(where s.points>0)::bigint successful_slips
  from public.club_prediction_slips s
  where s.status='settled'
    and s.slip_date<date_trunc('month',(now() at time zone 'Europe/Berlin'))::date
  group by 1,2
 ), ranked as (
  select m.month_start,m.user_id,m.points,m.successful_slips,
    rank() over(partition by m.month_start order by m.points desc,m.successful_slips desc) winner_rank
  from monthly m
 )
 select r.month_start,coalesce(p.display_name,'MrBet Member'),r.points,r.successful_slips
 from ranked r left join public.club_profiles p on p.user_id=r.user_id
 where r.winner_rank=1 and r.points>0
 order by r.month_start desc
 limit 24
$$;

create or replace function public.club_settle_prediction_fixtures(p_results jsonb)
returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare item jsonb; fid bigint; st text; gh integer; ga integer; changed integer:=0;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role required'; end if;
 if jsonb_typeof(p_results)<>'array' then raise exception 'invalid results'; end if;
 for item in select value from jsonb_array_elements(p_results) loop
  fid:=(item->>'fixture_id')::bigint; st:=item->>'status';
  gh:=nullif(item->>'home_goals','')::integer; ga:=nullif(item->>'away_goals','')::integer;
  update public.club_prediction_fixtures set status=st,home_goals=gh,away_goals=ga,updated_at=now()
   where fixture_id=fid;
  if st in ('FT','AET','PEN','PST','CANC','ABD','AWD','WO') then
   with scored as (
    select p.slip_id,p.fixture_id,
      case when st in ('PST','CANC','ABD','AWD','WO') then null
       when (p.selection='home' and gh>ga) or (p.selection='draw' and gh=ga) or (p.selection='away' and gh<ga) then true else false end correct
    from public.club_prediction_picks p join public.club_prediction_slips s on s.id=p.slip_id
    where p.fixture_id=fid and s.status='open'
   )
   update public.club_prediction_picks p set is_correct=sc.correct from scored sc
    where p.slip_id=sc.slip_id and p.fixture_id=sc.fixture_id;
  end if;
  changed:=changed+1;
 end loop;
 update public.club_prediction_slips s set
  status='settled',
  correct_picks=(select count(*) from public.club_prediction_picks p where p.slip_id=s.id and p.is_correct=true),
  points=(
   select case
    when count(*)=count(*) filter(where p.is_correct is true) then
     case count(*) when 1 then 1 when 2 then 2 when 3 then 3 when 4 then 5 when 5 then 7 else 0 end
    else 0 end
   from public.club_prediction_picks p where p.slip_id=s.id
  ),
  settled_at=now()
 where s.status='open' and not exists (
   select 1 from public.club_prediction_picks p join public.club_prediction_fixtures f using(fixture_id)
   where p.slip_id=s.id and f.status not in ('FT','AET','PEN','PST','CANC','ABD','AWD','WO')
 );
 return changed;
end $$;

revoke all on function public.club_submit_prediction_slip(jsonb) from public,anon;
revoke all on function public.club_get_prediction_leaderboard(text) from public,anon;
revoke all on function public.club_get_prediction_hall_of_fame() from public,anon;
revoke all on function public.club_settle_prediction_fixtures(jsonb) from public,anon,authenticated;
grant execute on function public.club_submit_prediction_slip(jsonb) to authenticated;
grant execute on function public.club_get_prediction_leaderboard(text) to authenticated;
grant execute on function public.club_get_prediction_hall_of_fame() to authenticated;
grant execute on function public.club_settle_prediction_fixtures(jsonb) to service_role;
