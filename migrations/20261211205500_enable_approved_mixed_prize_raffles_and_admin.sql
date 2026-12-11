insert into public.club_admins(user_id)
values ('a99ff415-8b16-45c4-83ca-a045df2ced28'::uuid)
on conflict (user_id) do nothing;

alter table public.club_raffles drop constraint club_raffles_check1;

create or replace function public.club_admin_publish_raffle(p_raffle_id uuid,p_legal_approved boolean default false)
returns void language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare r public.club_raffles%rowtype;
begin
 if auth.uid() is null or not private.is_club_admin() then raise exception 'admin only'; end if;
 select * into r from public.club_raffles where id=p_raffle_id for update;
 if not found then raise exception 'raffle not found'; end if;
 if r.status<>'draft' then raise exception 'raffle is not a draft'; end if;
 if r.prize_type<>'virtual' and not p_legal_approved then raise exception 'legal approval confirmation required'; end if;
 update public.club_raffles set status='open',legal_approved=(r.prize_type='virtual' or p_legal_approved) where id=p_raffle_id;
end $$;

create or replace function public.club_join_raffle(p_raffle_id uuid,p_entries integer default 1)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare uid uuid:=auth.uid(); r public.club_raffles%rowtype; wallet public.club_wallets%rowtype; current_entries integer; total_cost bigint;
begin
 if uid is null then raise exception 'authentication required'; end if;
 if p_entries<1 or p_entries>20 then raise exception 'invalid entry count'; end if;
 select * into r from public.club_raffles where id=p_raffle_id for update;
 if not found or r.status<>'open' or now()<r.starts_at or now()>=r.ends_at then raise exception 'raffle unavailable'; end if;
 if r.prize_type<>'virtual' and not r.legal_approved then raise exception 'raffle not legally approved'; end if;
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

create or replace function public.club_admin_draw_raffle(p_raffle_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare winner uuid; r public.club_raffles%rowtype;
begin
 if auth.uid() is null or not private.is_club_admin() then raise exception 'admin only'; end if;
 select * into r from public.club_raffles where id=p_raffle_id for update;
 if not found or r.status<>'open' or r.ends_at>now() then raise exception 'raffle is not eligible for drawing'; end if;
 if r.prize_type<>'virtual' and not r.legal_approved then raise exception 'raffle not legally approved'; end if;
 select user_id into winner from public.club_raffle_entries where raffle_id=p_raffle_id order by gen_random_uuid() limit 1;
 update public.club_raffles set status='drawn',winner_user_id=winner,drawn_at=now() where id=p_raffle_id;
 return jsonb_build_object('winner_user_id',winner,'drawn_at',now(),'prize_type',r.prize_type,'prize_label',r.prize_label);
end $$;

revoke all on function public.club_admin_publish_raffle(uuid,boolean) from public,anon;
revoke all on function public.club_join_raffle(uuid,integer) from public,anon;
revoke all on function public.club_admin_draw_raffle(uuid) from public,anon;
grant execute on function public.club_admin_publish_raffle(uuid,boolean) to authenticated;
grant execute on function public.club_join_raffle(uuid,integer) to authenticated;
grant execute on function public.club_admin_draw_raffle(uuid) to authenticated;
