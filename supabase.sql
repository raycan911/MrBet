-- Einmal im Supabase-Dashboard unter "SQL Editor" ausführen.
create table if not exists member_tips (
  datum date primary key,
  kombi jsonb not null,
  created_at timestamptz default now()
);
create table if not exists member_bilanz (
  id int primary key,
  daten jsonb not null
);
alter table member_tips enable row level security;
alter table member_bilanz enable row level security;
-- Nur angemeldete Nutzer dürfen lesen. Schreiben darf nur das Skript (service_role umgeht diese Regeln).
create policy "Mitglieder lesen Tipps" on member_tips for select to authenticated using (true);
create policy "Mitglieder lesen Bilanz" on member_bilanz for select to authenticated using (true);