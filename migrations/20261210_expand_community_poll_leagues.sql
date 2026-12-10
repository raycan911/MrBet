-- MrBet: Umfrage um weitere Top-Ligen erweitern
-- Die bestehenden vier Optionen bleiben an denselben Indizes, damit bereits abgegebene Stimmen
-- weiterhin korrekt zugeordnet bleiben. Es werden nur Optionen am Ende ergänzt.

update public.community_polls
set options = '[
  "Bundesliga",
  "Premier League",
  "Champions League",
  "La Liga",
  "Serie A",
  "Süper Lig",
  "Ligue 1",
  "2. Bundesliga"
]'::jsonb
where id = '6f0b1c42-3c72-4d9d-9f4d-6a4a8f3d9b21'
  and is_active = true;
