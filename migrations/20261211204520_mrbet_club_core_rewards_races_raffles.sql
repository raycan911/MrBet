create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table public.club_profiles (
 user_id uuid primary key references auth.users(id) on delete cascade,
 display_name text not null default 'MrBet Member' check (char_length(display_name) between 2 and 24),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.club_wallets (
 user_id uuid primary key references auth.users(id) on delete cascade,
 coins bigint not null default 0 check (coins >= 0), xp bigint not null default 0 check (xp >= 0),
 level integer not null default 1 check (level >= 1), login_streak integer not null default 0 check (login_streak >= 0),
 last_login_reward date, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.club_coin_ledger (
 id bigint generated always as identity primary key, user_id uuid not null references auth.users(id) on delete cascade,
 amount bigint not null, reason text not null, reference_id uuid, created_at timestamptz not null default now()
);
create index club_coin_ledger_user_created_idx on public.club_coin_ledger(user_id,created_at desc);
create table public.club_races (
 id uuid primary key default gen_random_uuid(), title text not null,
 race_type text not null check (race_type in ('daily','weekly','monthly')),
 starts_at timestamptz not null, ends_at timestamptz not null,
 status text not null default 'active' check (status in ('draft','active','finished')),
 created_at timestamptz not null default now(), check (ends_at > starts_at)
);
create table public.club_race_entries (
 race_id uuid not null references public.club_races(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 score bigint not null default 0 check (score >= 0), joined_at timestamptz not null default now(),
 primary key (race_id,user_id)
);
create index club_race_entries_score_idx on public.club_race_entries(race_id,score desc);
create table public.club_raffles (
 id uuid primary key default gen_random_uuid(), title text not null, description text not null default '',
 prize_type text not null check (prize_type in ('cash','voucher','physical','digital','virtual')),
 prize_label text not null, image_url text, coin_cost integer not null check (coin_cost > 0),
 max_entries_per_user integer not null default 5 check (max_entries_per_user between 1 and 100),
 starts_at timestamptz not null, ends_at timestamptz not null,
 status text not null default 'draft' check (status in ('draft','open','closed','drawn','cancelled')),
 legal_approved boolean not null default false, winner_user_id uuid references auth.users(id), drawn_at timestamptz,
 created_by uuid references auth.users(id), created_at timestamptz not null default now(),
 check (ends_at > starts_at), check (prize_type = 'virtual' or status <> 'open')
);
create table public.club_raffle_entries (
 id uuid primary key default gen_random_uuid(), raffle_id uuid not null references public.club_raffles(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade, created_at timestamptz not null default now()
);
create index club_raffle_entries_raffle_idx on public.club_raffle_entries(raffle_id);
create index club_raffle_entries_user_idx on public.club_raffle_entries(user_id,created_at desc);
create table public.club_admins(user_id uuid primary key references auth.users(id) on delete cascade,created_at timestamptz not null default now());
create table public.club_quiz_questions (
 id integer generated always as identity primary key, question text not null,
 options jsonb not null check (jsonb_typeof(options)='array' and jsonb_array_length(options)=4),
 correct_index integer not null check (correct_index between 0 and 3), explanation text not null
);
create table public.club_quiz_attempts (
 user_id uuid not null references auth.users(id) on delete cascade, question_date date not null,
 question_id integer not null references public.club_quiz_questions(id),
 answer_index integer not null check (answer_index between 0 and 3), is_correct boolean not null,
 created_at timestamptz not null default now(), primary key(user_id,question_date)
);

alter table public.club_profiles enable row level security;
alter table public.club_wallets enable row level security;
alter table public.club_coin_ledger enable row level security;
alter table public.club_races enable row level security;
alter table public.club_race_entries enable row level security;
alter table public.club_raffles enable row level security;
alter table public.club_raffle_entries enable row level security;
alter table public.club_admins enable row level security;
alter table public.club_quiz_questions enable row level security;
alter table public.club_quiz_attempts enable row level security;
create policy "club profiles are public" on public.club_profiles for select to authenticated using (true);
create policy "users update own club profile" on public.club_profiles for update to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
create policy "users read own wallet" on public.club_wallets for select to authenticated using (auth.uid()=user_id);
create policy "users read own coin history" on public.club_coin_ledger for select to authenticated using (auth.uid()=user_id);
create policy "active races are visible" on public.club_races for select to authenticated using (status='active');
create policy "users read own race entries" on public.club_race_entries for select to authenticated using (auth.uid()=user_id);
create policy "visible raffles" on public.club_raffles for select to authenticated using (status in ('open','closed','drawn'));
create policy "users read own raffle entries" on public.club_raffle_entries for select to authenticated using (auth.uid()=user_id);
create policy "users read own quiz attempts" on public.club_quiz_attempts for select to authenticated using (auth.uid()=user_id);

insert into public.club_quiz_questions(question,options,correct_index,explanation) values
('Wie viele Spieler stehen bei einer Fußballmannschaft regulär gleichzeitig auf dem Feld?','["9","10","11","12"]',2,'Eine Mannschaft spielt regulär mit elf Spielern inklusive Torwart.'),
('Wie heißt der Punktestand 40:40 im Tennis?','["Tie-Break","Deuce","Break","Love"]',1,'Bei 40:40 spricht man von Einstand oder Deuce.'),
('Wie lange dauert ein reguläres Basketballspiel in der NBA ohne Verlängerung?','["40 Minuten","48 Minuten","60 Minuten","90 Minuten"]',1,'Ein NBA-Spiel besteht aus vier Vierteln zu je zwölf Minuten.'),
('Wie viele Ringe hat das olympische Symbol?','["4","5","6","7"]',1,'Das olympische Symbol besteht aus fünf verbundenen Ringen.'),
('Wie viele Punkte zählt ein Touchdown im American Football?','["3","5","6","7"]',2,'Ein Touchdown zählt sechs Punkte; der Zusatzversuch folgt danach.');
insert into public.club_races(title,race_type,starts_at,ends_at,status)
values ('MrBet Weekly Race','weekly',now(),now()+interval '7 days','active');
insert into public.club_raffles(title,description,prize_type,prize_label,coin_cost,max_entries_per_user,starts_at,ends_at,status,legal_approved)
values ('MrBet Club – Virtual Starter Draw','Sammle Coins und nimm an unserer ersten virtuellen Verlosung teil. Der Preis ist rein digital und hat keinen Geld- oder Auszahlungswert.','virtual','Exklusives MrBet-Profil-Badge',50,5,now(),now()+interval '14 days','open',true);

create or replace function private.is_club_admin()
returns boolean language sql stable security definer set search_path=pg_catalog,public,private
as $$ select exists(select 1 from public.club_admins where user_id=auth.uid()) $$;

create or replace function public.club_claim_daily_reward()
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare uid uuid:=auth.uid(); today date:=(now() at time zone 'UTC')::date; streak integer; reward integer:=50; xp_reward integer:=25; wallet public.club_wallets%rowtype;
begin
 if uid is null then raise exception 'authentication required'; end if;
 insert into public.club_wallets(user_id) values(uid) on conflict(user_id) do nothing;
 insert into public.club_profiles(user_id) values(uid) on conflict(user_id) do nothing;
 select * into wallet from public.club_wallets where user_id=uid for update;
 if wallet.last_login_reward=today then raise exception 'daily reward already claimed'; end if;
 streak:=case when wallet.last_login_reward=today-1 then wallet.login_streak+1 else 1 end;
 if streak=3 then reward:=reward+75; elsif streak=7 then reward:=reward+200; elsif streak=14 then reward:=reward+400; elsif streak=30 then reward:=reward+1000; end if;
 update public.club_wallets set coins=coins+reward,xp=xp+xp_reward,level=1+floor((xp+xp_reward)/500.0)::integer,login_streak=streak,last_login_reward=today,updated_at=now() where user_id=uid returning * into wallet;
 insert into public.club_coin_ledger(user_id,amount,reason) values(uid,reward,'daily_login');
 update public.club_race_entries e set score=score+xp_reward from public.club_races r where e.race_id=r.id and e.user_id=uid and r.status='active' and now() between r.starts_at and r.ends_at;
 return jsonb_build_object('coins_awarded',reward,'xp_awarded',xp_reward,'streak',streak,'wallet',to_jsonb(wallet));
end $$;

create or replace function public.club_join_race(p_race_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare uid uuid:=auth.uid(); r public.club_races%rowtype;
begin
 if uid is null then raise exception 'authentication required'; end if;
 select * into r from public.club_races where id=p_race_id and status='active' and now() between starts_at and ends_at;
 if not found then raise exception 'race is not active'; end if;
 insert into public.club_wallets(user_id) values(uid) on conflict do nothing;
 insert into public.club_profiles(user_id) values(uid) on conflict do nothing;
 insert into public.club_race_entries(race_id,user_id) values(p_race_id,uid) on conflict do nothing;
 return jsonb_build_object('joined',true,'race_id',p_race_id);
end $$;

create or replace function public.club_get_leaderboard(p_race_id uuid default null)
returns table(rank bigint,user_id uuid,display_name text,score bigint,level integer)
language sql stable security definer set search_path=pg_catalog,public,private
as $$
 select row_number() over(order by coalesce(e.score,w.xp,0) desc,w.updated_at asc),w.user_id,
 coalesce(p.display_name,'MrBet Member'),coalesce(e.score,w.xp,0),w.level
 from public.club_wallets w left join public.club_profiles p on p.user_id=w.user_id
 left join public.club_race_entries e on e.user_id=w.user_id and e.race_id=p_race_id
 where (p_race_id is null or e.race_id is not null)
 order by coalesce(e.score,w.xp,0) desc,w.updated_at asc limit 100
$$;

create or replace function public.club_get_daily_quiz()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,private
as $$
declare q public.club_quiz_questions%rowtype; uid uuid:=auth.uid(); qdate date:=(now() at time zone 'UTC')::date; attempt public.club_quiz_attempts%rowtype; played boolean:=false;
begin
 if uid is null then raise exception 'authentication required'; end if;
 select * into q from public.club_quiz_questions where id=1+((qdate-date '2026-01-01')%5);
 select * into attempt from public.club_quiz_attempts where user_id=uid and question_date=qdate;
 played:=found;
 return jsonb_build_object('id',q.id,'question',q.question,'options',q.options,'already_played',played,'is_correct',attempt.is_correct,'explanation',case when played then q.explanation else null end);
end $$;

create or replace function public.club_submit_daily_quiz(p_answer_index integer)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare uid uuid:=auth.uid(); qdate date:=(now() at time zone 'UTC')::date; q public.club_quiz_questions%rowtype; correct boolean; reward_coins integer:=0; reward_xp integer:=0; inserted integer;
begin
 if uid is null then raise exception 'authentication required'; end if;
 if p_answer_index not between 0 and 3 then raise exception 'invalid answer'; end if;
 select * into q from public.club_quiz_questions where id=1+((qdate-date '2026-01-01')%5);
 correct:=q.correct_index=p_answer_index;
 insert into public.club_wallets(user_id) values(uid) on conflict do nothing;
 insert into public.club_profiles(user_id) values(uid) on conflict do nothing;
 insert into public.club_quiz_attempts(user_id,question_date,question_id,answer_index,is_correct) values(uid,qdate,q.id,p_answer_index,correct) on conflict do nothing;
 get diagnostics inserted=row_count;
 if inserted=0 then raise exception 'quiz already completed today'; end if;
 if correct then reward_coins:=25; reward_xp:=100; end if;
 update public.club_wallets set coins=coins+reward_coins,xp=xp+reward_xp,level=1+floor((xp+reward_xp)/500.0)::integer,updated_at=now() where user_id=uid;
 if reward_coins>0 then insert into public.club_coin_ledger(user_id,amount,reason) values(uid,reward_coins,'daily_quiz_correct'); end if;
 update public.club_race_entries e set score=score+reward_xp from public.club_races r where e.race_id=r.id and e.user_id=uid and r.status='active' and now() between r.starts_at and r.ends_at;
 return jsonb_build_object('correct',correct,'coins_awarded',reward_coins,'xp_awarded',reward_xp,'explanation',q.explanation);
end $$;

create or replace function public.club_list_raffles()
returns table(id uuid,title text,description text,prize_type text,prize_label text,image_url text,coin_cost integer,max_entries_per_user integer,starts_at timestamptz,ends_at timestamptz,status text,entry_count bigint,my_entries bigint)
language sql stable security definer set search_path=pg_catalog,public,private
as $$
 select r.id,r.title,r.description,r.prize_type,r.prize_label,r.image_url,r.coin_cost,r.max_entries_per_user,r.starts_at,r.ends_at,r.status,
 (select count(*) from public.club_raffle_entries e where e.raffle_id=r.id),
 (select count(*) from public.club_raffle_entries e where e.raffle_id=r.id and e.user_id=auth.uid())
 from public.club_raffles r where r.status in ('open','closed','drawn') order by r.created_at desc
$$;

create or replace function public.club_join_raffle(p_raffle_id uuid,p_entries integer default 1)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare uid uuid:=auth.uid(); r public.club_raffles%rowtype; wallet public.club_wallets%rowtype; current_entries integer; total_cost bigint;
begin
 if uid is null then raise exception 'authentication required'; end if;
 if p_entries<1 or p_entries>20 then raise exception 'invalid entry count'; end if;
 select * into r from public.club_raffles where id=p_raffle_id for update;
 if not found or r.status<>'open' or r.prize_type<>'virtual' or now()<r.starts_at or now()>=r.ends_at then raise exception 'raffle unavailable'; end if;
 insert into public.club_wallets(user_id) values(uid) on conflict do nothing;
 select * into wallet from public.club_wallets where user_id=uid for update;
 select count(*) into current_entries from public.club_raffle_entries where raffle_id=p_raffle_id and user_id=uid;
 if current_entries+p_entries>r.max_entries_per_user then raise exception 'entry limit reached'; end if;
 total_cost:=r.coin_cost*p_entries;
 if wallet.coins<total_cost then raise exception 'not enough coins'; end if;
 update public.club_wallets set coins=coins-total_cost,updated_at=now() where user_id=uid;
 insert into public.club_raffle_entries(raffle_id,user_id) select p_raffle_id,uid from generate_series(1,p_entries);
 insert into public.club_coin_ledger(user_id,amount,reason,reference_id) values(uid,-total_cost,'raffle_entry',p_raffle_id);
 return jsonb_build_object('entries_added',p_entries,'coins_spent',total_cost);
end $$;

create or replace function public.club_admin_create_raffle(p_title text,p_description text,p_prize_type text,p_prize_label text,p_coin_cost integer,p_max_entries integer,p_starts_at timestamptz,p_ends_at timestamptz)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare new_id uuid;
begin
 if auth.uid() is null or not private.is_club_admin() then raise exception 'admin only'; end if;
 if p_prize_type not in ('cash','voucher','physical','digital','virtual') then raise exception 'invalid prize type'; end if;
 insert into public.club_raffles(title,description,prize_type,prize_label,coin_cost,max_entries_per_user,starts_at,ends_at,status,legal_approved,created_by)
 values(left(trim(p_title),100),left(coalesce(p_description,''),1000),p_prize_type,left(trim(p_prize_label),160),p_coin_cost,p_max_entries,p_starts_at,p_ends_at,'draft',false,auth.uid())
 returning id into new_id;
 return new_id;
end $$;

create or replace function public.club_admin_publish_raffle(p_raffle_id uuid,p_legal_approved boolean default false)
returns void language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare r public.club_raffles%rowtype;
begin
 if auth.uid() is null or not private.is_club_admin() then raise exception 'admin only'; end if;
 select * into r from public.club_raffles where id=p_raffle_id for update;
 if not found then raise exception 'raffle not found'; end if;
 if r.prize_type<>'virtual' then
  if not p_legal_approved then raise exception 'legal review required before publishing non-virtual prizes'; end if;
  raise exception 'non-virtual prize draws are disabled pending a separate compliance implementation';
 end if;
 if r.status<>'draft' then raise exception 'raffle is not a draft'; end if;
 update public.club_raffles set status='open',legal_approved=true where id=p_raffle_id;
end $$;

create or replace function public.club_admin_draw_raffle(p_raffle_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare winner uuid;
begin
 if auth.uid() is null or not private.is_club_admin() then raise exception 'admin only'; end if;
 update public.club_raffles set status='closed' where id=p_raffle_id and status='open' and ends_at<=now() and prize_type='virtual';
 if not found then raise exception 'raffle is not eligible for drawing'; end if;
 select user_id into winner from public.club_raffle_entries where raffle_id=p_raffle_id order by gen_random_uuid() limit 1;
 update public.club_raffles set status='drawn',winner_user_id=winner,drawn_at=now() where id=p_raffle_id;
 return jsonb_build_object('winner_user_id',winner,'drawn_at',now());
end $$;

create or replace function public.club_admin_set_display_name(p_display_name text)
returns void language plpgsql security definer set search_path=pg_catalog,public
as $$
begin
 if auth.uid() is null then raise exception 'authentication required'; end if;
 if char_length(trim(p_display_name)) not between 2 and 24 then raise exception 'display name must be 2-24 characters'; end if;
 insert into public.club_profiles(user_id,display_name) values(auth.uid(),trim(p_display_name))
 on conflict(user_id) do update set display_name=excluded.display_name,updated_at=now();
end $$;

revoke all on all functions in schema public from public,anon;
grant execute on function public.club_claim_daily_reward() to authenticated;
grant execute on function public.club_join_race(uuid) to authenticated;
grant execute on function public.club_get_leaderboard(uuid) to authenticated;
grant execute on function public.club_get_daily_quiz() to authenticated;
grant execute on function public.club_submit_daily_quiz(integer) to authenticated;
grant execute on function public.club_list_raffles() to authenticated;
grant execute on function public.club_join_raffle(uuid,integer) to authenticated;
grant execute on function public.club_admin_create_raffle(text,text,text,text,integer,integer,timestamptz,timestamptz) to authenticated;
grant execute on function public.club_admin_publish_raffle(uuid,boolean) to authenticated;
grant execute on function public.club_admin_draw_raffle(uuid) to authenticated;
grant execute on function public.club_admin_set_display_name(text) to authenticated;
grant select on public.club_profiles,public.club_wallets,public.club_coin_ledger,public.club_races,public.club_race_entries,public.club_raffles,public.club_raffle_entries,public.club_quiz_attempts to authenticated;
grant update(display_name) on public.club_profiles to authenticated;
