-- MrBet Community-Umfrage
-- Einmal im Supabase-Dashboard unter SQL Editor ausführen.
-- Abstimmen dürfen nur angemeldete Konten; pro Umfrage ist eine Stimme pro Konto möglich.
-- Vor einer neuen Umfrage die bisherige mit UPDATE community_polls SET is_active = false WHERE is_active = true deaktivieren.
-- Die Stimmen-Tabelle ist nicht direkt lesbar. Ergebnisse kommen ausschließlich über RPC.

create table if not exists public.community_polls (
  id uuid primary key default gen_random_uuid(),
  question text not null,
  options jsonb not null check (jsonb_typeof(options) = 'array' and jsonb_array_length(options) between 2 and 8),
  is_active boolean not null default true,
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  created_at timestamptz not null default now(),
  check (ends_at is null or ends_at > starts_at)
);

create unique index if not exists community_polls_one_active
  on public.community_polls (is_active) where is_active = true;

create table if not exists public.community_votes (
  poll_id uuid not null references public.community_polls(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  option_index integer not null check (option_index >= 0),
  created_at timestamptz not null default now(),
  primary key (poll_id, user_id)
);

alter table public.community_polls enable row level security;
alter table public.community_votes enable row level security;

create or replace function public.get_active_community_poll()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  p public.community_polls%rowtype;
  result_counts jsonb;
  vote_total integer;
  own_vote integer;
begin
  if auth.uid() is null then
    raise exception 'authentication required';
  end if;

  select * into p
  from public.community_polls
  where is_active = true
    and starts_at <= now()
    and (ends_at is null or ends_at > now())
  order by created_at desc
  limit 1;

  if not found then
    return jsonb_build_object('poll', null, 'counts', '[]'::jsonb, 'total_votes', 0, 'my_vote', null);
  end if;

  select coalesce(jsonb_agg(coalesce(v.vote_count, 0) order by options.option_index), '[]'::jsonb)
    into result_counts
  from jsonb_array_elements(p.options) with ordinality as options(option, option_index)
  left join (
    select option_index, count(*)::integer as vote_count
    from public.community_votes
    where poll_id = p.id
    group by option_index
  ) v on v.option_index = options.option_index - 1;

  select count(*)::integer into vote_total
  from public.community_votes where poll_id = p.id;

  select option_index into own_vote
  from public.community_votes
  where poll_id = p.id and user_id = auth.uid();

  return jsonb_build_object(
    'poll', jsonb_build_object('id', p.id, 'question', p.question, 'options', p.options, 'ends_at', p.ends_at),
    'counts', result_counts,
    'total_votes', vote_total,
    'my_vote', own_vote
  );
end;
$$;

create or replace function public.vote_community_poll(p_poll_id uuid, p_option_index integer)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  p public.community_polls%rowtype;
  inserted_count integer;
begin
  if auth.uid() is null then
    raise exception 'authentication required';
  end if;

  select * into p
  from public.community_polls
  where id = p_poll_id
    and is_active = true
    and starts_at <= now()
    and (ends_at is null or ends_at > now())
  for update;

  if not found then
    raise exception 'poll is not active';
  end if;

  if p_option_index is null or p_option_index < 0 or p_option_index >= jsonb_array_length(p.options) then
    raise exception 'invalid poll option';
  end if;

  insert into public.community_votes (poll_id, user_id, option_index)
  values (p.id, auth.uid(), p_option_index)
  on conflict (poll_id, user_id) do nothing;

  get diagnostics inserted_count = row_count;
  if inserted_count = 0 then
    raise exception 'already voted';
  end if;

  return public.get_active_community_poll();
end;
$$;

revoke all on function public.get_active_community_poll() from public, anon;
revoke all on function public.vote_community_poll(uuid, integer) from public, anon;
grant execute on function public.get_active_community_poll() to authenticated;
grant execute on function public.vote_community_poll(uuid, integer) to authenticated;

insert into public.community_polls (id, question, options, is_active)
values (
  '6f0b1c42-3c72-4d9d-9f4d-6a4a8f3d9b21',
  'Welche Liga verfolgst du am liebsten?',
  '["Bundesliga", "Premier League", "Champions League", "La Liga"]'::jsonb,
  true
)
on conflict (id) do nothing;
