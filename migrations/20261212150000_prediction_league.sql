-- MrBet Prediction League: immutable daily football slips and verified settlement.
create table public.club_prediction_fixtures (
  fixture_id bigint primary key,
  match_date date not null,
  kickoff timestamptz not null,
  league text not null,
  home_team text not null,
  away_team text not null,
  status text not null default 'NS',
  home_goals integer,
  away_goals integer,
  updated_at timestamptz not null default now()
);
create index club_prediction_fixtures_date_idx on public.club_prediction_fixtures(match_date,kickoff);
create table public.club_prediction_slips (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  slip_date date not null,
  submitted_at timestamptz not null default now(),
  status text not null default 'open' check(status in ('open','settled')),
  points integer not null default 0 check(points>=0),
  correct_picks integer not null default 0 check(correct_picks>=0),
  settled_at timestamptz,
  unique(user_id,slip_date)
);
create index club_prediction_slips_date_idx on public.club_prediction_slips(slip_date desc);
create table public.club_prediction_picks (
  slip_id uuid not null references public.club_prediction_slips(id) on delete cascade,
  fixture_id bigint not null references public.club_prediction_fixtures(fixture_id),
  selection text not null check(selection in ('home','draw','away')),
  is_correct boolean,
  primary key(slip_id,fixture_id)
);
alter table public.club_prediction_fixtures enable row level security;
alter table public.club_prediction_slips enable row level security;
alter table public.club_prediction_picks enable row level security;
create policy "authenticated users read prediction fixtures" on public.club_prediction_fixtures for select to authenticated using (true);
create policy "users read own prediction slips" on public.club_prediction_slips for select to authenticated using (auth.uid()=user_id);
create policy "users read own prediction picks" on public.club_prediction_picks for select to authenticated using (
 exists(select 1 from public.club_prediction_slips s where s.id=slip_id and s.user_id=auth.uid())
);
revoke all on public.club_prediction_fixtures,public.club_prediction_slips,public.club_prediction_picks from anon,authenticated;
grant select on public.club_prediction_fixtures to authenticated;
grant select on public.club_prediction_slips,public.club_prediction_picks to authenticated;

create or replace function public.club_submit_prediction_slip(p_picks jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public
as $$
declare uid uuid:=auth.uid(); d date:=(now() at time zone 'Europe/Berlin')::date;
  n integer; item jsonb; f public.club_prediction_fixtures%rowtype; new_slip uuid;
begin
 if uid is null then raise exception 'authentication required'; end if;
 if jsonb_typeof(p_picks)<>'array' then raise exception 'invalid picks'; end if;
 n:=jsonb_array_length(p_picks);
 if n<1 or n>10 then raise exception 'Bitte wähle 1 bis 10 Spiele.'; end if;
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

create or replace function public.club_get_my_prediction_slip()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public
as $$
declare uid uuid:=auth.uid(); d date:=(now() at time zone 'Europe/Berlin')::date; s public.club_prediction_slips%rowtype;
begin
 if uid is null then raise exception 'authentication required'; end if;
 select * into s from public.club_prediction_slips where user_id=uid and slip_date=d;
 if not found then return null; end if;
 return jsonb_build_object('id',s.id,'slip_date',s.slip_date,'submitted_at',s.submitted_at,
 'status',s.status,'points',s.points,'correct_picks',s.correct_picks,
 'picks',(select coalesce(jsonb_agg(jsonb_build_object('fixture_id',p.fixture_id,'selection',p.selection,
 'is_correct',p.is_correct,'home_team',f.home_team,'away_team',f.away_team,'league',f.league,
 'kickoff',f.kickoff,'home_goals',f.home_goals,'away_goals',f.away_goals,'status',f.status)
 order by f.kickoff),'[]'::jsonb) from public.club_prediction_picks p join public.club_prediction_fixtures f using(fixture_id) where p.slip_id=s.id));
end $$;

create or replace function public.club_get_prediction_leaderboard(p_period text default 'all')
returns table(rank bigint,display_name text,points bigint,slips bigint,correct_picks bigint)
language sql stable security definer set search_path=pg_catalog,public
as $$
 with scores as (
  select s.user_id,sum(s.points)::bigint points,count(*)::bigint slips,
    sum(s.correct_picks)::bigint correct_picks
  from public.club_prediction_slips s
  where s.status='settled'
   and (p_period='all' or (p_period='month' and s.slip_date>=date_trunc('month',(now() at time zone 'Europe/Berlin'))::date))
  group by s.user_id
 ), ranked as (
  select row_number() over(order by points desc,correct_picks desc,slips asc) rank,
    coalesce(p.display_name,'MrBet Member') display_name,
    sc.points,sc.slips,sc.correct_picks
  from scores sc left join public.club_profiles p on p.user_id=sc.user_id
 )
 select * from ranked order by rank limit 100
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
  points=(select count(*)*3 from public.club_prediction_picks p where p.slip_id=s.id and p.is_correct=true),
  settled_at=now()
 where s.status='open' and not exists (
   select 1 from public.club_prediction_picks p join public.club_prediction_fixtures f using(fixture_id)
   where p.slip_id=s.id and f.status not in ('FT','AET','PEN','PST','CANC','ABD','AWD','WO')
 );
 return changed;
end $$;

revoke all on function public.club_submit_prediction_slip(jsonb) from public,anon;
revoke all on function public.club_get_my_prediction_slip() from public,anon;
revoke all on function public.club_get_prediction_leaderboard(text) from public,anon;
revoke all on function public.club_settle_prediction_fixtures(jsonb) from public,anon,authenticated;
grant execute on function public.club_submit_prediction_slip(jsonb) to authenticated;
grant execute on function public.club_get_my_prediction_slip() to authenticated;
grant execute on function public.club_get_prediction_leaderboard(text) to authenticated;
grant execute on function public.club_settle_prediction_fixtures(jsonb) to service_role;
