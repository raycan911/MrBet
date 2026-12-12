"""Tagesschein: holt Fußball-Spiele, Quoten, Form, Direktvergleiche und Ausfälle
(API-Football), berechnet Kennzahlen, lässt OpenAI daraus einen Kombischein mit
Analysen schreiben, prüft die Analysen in einem zweiten Durchlauf gegen die Daten,
speichert tips.json + Archiv, trägt Ergebnisse nach und baut archiv/bilanz.json.
Schlüssel kommen NUR aus Umgebungsvariablen."""
import os, sys, json, glob, datetime as dt
from zoneinfo import ZoneInfo
import requests
from openai import OpenAI

AF_KEY = os.environ["APIFOOTBALL_KEY"].strip()
os.environ["OPENAI_API_KEY"] = os.environ["OPENAI_API_KEY"].strip()
MODEL = os.environ.get("OPENAI_MODEL", "gpt-4o")  # Modellname bei OpenAI prüfen
TZ = "Europe/Berlin"
BASE = "https://v3.football.api-sports.io"
MAX_CAND = 10
LEAGUES = {78: "Bundesliga", 79: "2. Bundesliga", 39: "Premier League",
           140: "La Liga", 135: "Serie A", 61: "Ligue 1",
           2: "Champions League", 3: "Europa League"}  # Reihenfolge = Priorität


def api(path, **params):
    r = requests.get(f"{BASE}/{path}", headers={"x-apisports-key": AF_KEY},
                     params=params, timeout=30)
    r.raise_for_status()
    j = r.json()
    if j.get("errors"):
        print("API-Hinweis:", path, j["errors"])
    return j.get("response", [])


def odds_for(fid):
    out = {}
    for item in api("odds", fixture=fid):
        for bm in item.get("bookmakers", []):
            for bet in bm.get("bets", []):
                v = {x["value"]: float(x["odd"]) for x in bet["values"]}
                if bet["id"] == 1 and "home" not in out and {"Home", "Draw", "Away"} <= v.keys():
                    out.update(home=v["Home"], draw=v["Draw"], away=v["Away"])
                if bet["id"] == 8 and "btts" not in out and "Yes" in v:
                    out["btts"] = v["Yes"]
                if bet["id"] == 5 and "over25" not in out and "Over 2.5" in v:
                    out["over25"] = v["Over 2.5"]
        if {"home", "btts", "over25"} <= out.keys():
            break
    return out


def newest_first(ms):
    return sorted(ms, key=lambda x: x["fixture"]["timestamp"], reverse=True)


def match_line(f):
    g = f["goals"]
    d = f["fixture"]["date"][:10]
    return f'{d}: {f["teams"]["home"]["name"]} {g["home"]}:{g["away"]} {f["teams"]["away"]["name"]}'


def form_stats(team_id, matches):
    st = {"n": 0, "serie": [], "tore": 0, "gegentore": 0, "btts": 0, "over25": 0}
    for f in matches:
        gh, ga = f["goals"]["home"], f["goals"]["away"]
        if gh is None or ga is None:
            continue
        gf, gg = (gh, ga) if f["teams"]["home"]["id"] == team_id else (ga, gh)
        st["n"] += 1
        st["tore"] += gf
        st["gegentore"] += gg
        st["btts"] += int(gf > 0 and gg > 0)
        st["over25"] += int(gh + ga > 2)
        st["serie"].append("S" if gf > gg else "U" if gf == gg else "N")
    st["serie"] = "-".join(st["serie"])  # neueste zuerst
    return st


def h2h_stats(home_id, matches):
    st = {"n": 0, "heim_siege": 0, "remis": 0, "gast_siege": 0, "btts": 0, "over25": 0}
    for f in matches:
        gh, ga = f["goals"]["home"], f["goals"]["away"]
        if gh is None or ga is None:
            continue
        gf, gg = (gh, ga) if f["teams"]["home"]["id"] == home_id else (ga, gh)  # Sicht des heutigen Heimteams
        st["n"] += 1
        st["heim_siege"] += int(gf > gg)
        st["remis"] += int(gf == gg)
        st["gast_siege"] += int(gf < gg)
        st["btts"] += int(gf > 0 and gg > 0)
        st["over25"] += int(gh + ga > 2)
    return st


def candidate(f):
    fid = f["fixture"]["id"]
    odds = odds_for(fid)
    if "home" not in odds:
        return None
    hid, aid = f["teams"]["home"]["id"], f["teams"]["away"]["id"]
    fh = newest_first(api("fixtures", team=hid, last=5))
    fg = newest_first(api("fixtures", team=aid, last=5))
    hh = newest_first(api("fixtures/headtohead", h2h=f"{hid}-{aid}", last=5))
    inj = [f'{i["player"]["name"]} ({i["team"]["name"]}): {i["player"].get("reason")}'
           for i in api("injuries", fixture=fid)][:10]
    kick = dt.datetime.fromisoformat(f["fixture"]["date"]).strftime("%H:%M")
    return {
        "fixture_id": fid, "liga": LEAGUES[f["league"]["id"]], "anstoss": kick,
        "anstoss_iso": f["fixture"]["date"],
        "heim": f["teams"]["home"]["name"], "gast": f["teams"]["away"]["name"],
        "quoten": odds,
        "form_heim": [match_line(x) for x in fh],
        "form_gast": [match_line(x) for x in fg],
        "direktvergleich": [match_line(x) for x in hh],
        "verletzungen_gemeldet": inj,
        "stats": {"form_heim": form_stats(hid, fh), "form_gast": form_stats(aid, fg),
                  "direktvergleich": h2h_stats(hid, hh)},
    }


SYSTEM = (
    "Du bist Analyst einer deutschen Tippseite. Nutze AUSSCHLIESSLICH die gelieferten Daten: Form der letzten 5 "
    "Spiele, Direktvergleich, gemeldete Ausfälle und die daraus berechneten Kennzahlen unter 'stats' "
    "('serie' ist neueste zuerst; S=Sieg, U=Unentschieden, N=Niederlage). Jede Aussage muss durch diese Daten "
    "gedeckt sein. Verwende ausschließlich konkrete, direkt ablesbare Zahlen oder Ergebnisse aus den gelieferten "
    "Daten. Vermeide pauschale oder wertende Formulierungen wie 'oft', 'regelmäßig', 'stark', 'zuletzt häufig', "
    "'in der Regel' oder 'hohe Wahrscheinlichkeit', sofern die Daten diese Aussage nicht exakt belegen. "
    "Wenn ein Feld nicht sicher belegbar ist, lasse es kurz und neutral oder leer. Erfinde nichts: keine "
    "Tabellenplätze, Spielstile, Trainerwechsel, Wetter, Motivation oder Verletzungen, die nicht in den Daten stehen. "
    "Fehlen Daten, sage das offen. Wähle Spiele und Märkte nach der Datenlage. Die Quoten zeigen nur, welche Märkte "
    "angeboten werden; nenne Quoten oder Wahrscheinlichkeiten nie als Begründung. Wähle genau {n} verschiedene Spiele (fixture_id), "
    "pro Spiel einen Markt aus: home, draw, away, btts, over25 (nur wenn eine Quote geliefert wurde). "
    "Nüchterner Ton, keine Gewinngarantien, keine Superlative. Antworte nur mit JSON: "
    '{"tipps":[{"fixture_id":0,"markt":"home","kurz":"1-2 Sätze","form":"","direktvergleich":"",'
    '"personal":"","risiko":"","fazit":""}]}'
)

CHECK = (
    "Du bist ein strenger, aber sachlicher Faktenprüfer. Prüfe jede konkrete Tatsachenbehauptung der Analyse "
    "gegen die gelieferten Spieldaten. Beanstande erfundene Details, falsche Zahlen/Ergebnisse, nicht belegte "
    "Verletzungen sowie Quoten oder Wahrscheinlichkeiten als Begründung. Beanstande keine vorsichtige, neutrale "
    "Formulierung und verlange keine zusätzlichen Aussagen. Eine Aussage wie 'in den letzten 5 Spielen 3 Siege' "
    "ist nur zulässig, wenn sie exakt aus den Daten folgt. Leere Felder sind erlaubt. Antworte nur mit JSON: "
    '{"ok":true,"probleme":["..."]}  (ok=false, sobald es mindestens ein Problem gibt)'
)


def chat(system, payload):
    resp = OpenAI().chat.completions.create(
        model=MODEL, response_format={"type": "json_object"},
        messages=[{"role": "system", "content": system},
                  {"role": "user", "content": json.dumps(payload, ensure_ascii=False)}])
    return json.loads(resp.choices[0].message.content)


def ask_openai(cands, today, hinweis="", n=3, extra=""):
    payload = {"datum": today, "spiele": cands}
    if hinweis:
        payload["hinweis_vom_faktencheck"] = "Behebe diese Probleme: " + hinweis
    return chat(SYSTEM.replace("{n}", str(n)) + extra, payload)["tipps"]


def form_text(team, st):
    """Erzeugt eine überprüfbare Kurzform ausschließlich aus berechneten Kennzahlen."""
    n = st["n"]
    if not n:
        return f"Für {team} liegen keine verwertbaren Formdaten vor."
    siege = st["serie"].count("S")
    remis = st["serie"].count("U")
    niederlagen = st["serie"].count("N")
    return (f"{team}: {siege} Siege, {remis} Unentschieden und {niederlagen} Niederlagen "
            f"in den letzten {n} ausgewerteten Spielen; {st['tore']} Tore erzielt, "
            f"{st['gegentore']} Gegentore.")


def h2h_text(st):
    n = st["n"]
    if not n:
        return "Keine verwertbaren Direktvergleichsdaten vorhanden."
    return (f"In {n} ausgewerteten direkten Duellen: {st['heim_siege']} Siege des heutigen Heimteams, "
            f"{st['remis']} Unentschieden und {st['gast_siege']} Siege des heutigen Auswärtsteams; "
            f"beide Teams trafen {st['btts']} Mal, über 2,5 Tore gab es {st['over25']} Mal.")


def analysis_from_stats(c, market):
    """Keine KI-Prosa übernehmen: alle sichtbaren Aussagen deterministisch aus API-Stats."""
    sh, sa = c["stats"]["form_heim"], c["stats"]["form_gast"]
    h2h = c["stats"]["direktvergleich"]
    form = form_text(c["heim"], sh) + " " + form_text(c["gast"], sa)
    direct = h2h_text(h2h)
    injuries = c.get("verletzungen_gemeldet") or []
    personal = ("Die API meldet folgende Ausfälle: " + "; ".join(injuries[:4])
                if injuries else "Für diese Partie sind in den gelieferten API-Daten keine Ausfälle gemeldet.")
    market_labels = {"home": f"Sieg {c['heim']}", "draw": "Unentschieden",
                     "away": f"Sieg {c['gast']}", "btts": "Beide Teams treffen",
                     "over25": "Über 2,5 Tore"}
    # Kurze, eigenständige Begründung statt einer Wiederholung der vollständigen Formstatistik.
    if market == "home":
        kurz = (f"{c['heim']}: {sh['serie'].count('S')} Siege aus {sh['n']} Spielen; "
                f"{c['gast']} kassierte {sa['gegentore']} Gegentore in {sa['n']} Spielen.")
    elif market == "away":
        kurz = (f"{c['gast']}: {sa['serie'].count('S')} Siege aus {sa['n']} Spielen; "
                f"{c['heim']} kassierte {sh['gegentore']} Gegentore in {sh['n']} Spielen.")
    elif market == "btts":
        kurz = (f"Beide Teams trafen in {sh['btts']} von {sh['n']} Spielen bei {c['heim']} "
                f"und {sa['btts']} von {sa['n']} Spielen bei {c['gast']}.")
    elif market == "over25":
        kurz = (f"Über 2,5 Tore gab es in {sh['over25']} von {sh['n']} Spielen bei {c['heim']} "
                f"und {sa['over25']} von {sa['n']} Spielen bei {c['gast']}.")
    else:
        kurz = (f"{c['heim']}: {sh['serie'].count('S')} Siege und {sh['serie'].count('U')} Remis; "
                f"{c['gast']}: {sa['serie'].count('S')} Siege und {sa['serie'].count('U')} Remis "
                f"in den jeweils letzten {min(sh['n'], sa['n'])} ausgewerteten Spielen.")
    risk = ("Die Quote ist keine Garantie; Formdaten beschreiben nur vergangene Spiele.")
    conclusion = (f"Ausgewählter Markt: {market_labels[market]}. "
                  "Die Zahlen beschreiben ausschließlich vergangene Spiele und sind keine Prognosegarantie.")
    return {"kurz": kurz, "form": form, "direktvergleich": direct, "personal": personal,
            "risiko": risk, "fazit": conclusion}


def build(tipps, cands, n=3):
    by_id = {c["fixture_id"]: c for c in cands}
    if len(tipps) != n or len({t["fixture_id"] for t in tipps}) != n:
        raise ValueError(f"Es müssen genau {n} verschiedene Spiele sein")
    stand = dt.datetime.now(dt.timezone.utc).strftime("%d.%m.%Y %H:%M UTC")
    out = []
    for t in tipps:
        c = by_id.get(t["fixture_id"])
        if not c or t["markt"] not in c["quoten"]:
            raise ValueError(f"Ungültiges Spiel oder Markt: {t.get('fixture_id')}/{t.get('markt')}")
        label = {"home": f'Sieg {c["heim"]}', "draw": "Unentschieden", "away": f'Sieg {c["gast"]}',
                 "btts": "Beide Teams treffen", "over25": "Über 2,5 Tore"}[t["markt"]]
        fakten = {k: c[k] for k in ("form_heim", "form_gast", "direktvergleich", "verletzungen_gemeldet", "stats")}
        fakten["stand"] = stand
        analyse = analysis_from_stats(c, t["markt"])
        out.append({"sport": "fussball", "fixture_id": c["fixture_id"], "markt": t["markt"],
                    "liga": c["liga"], "anstoss": c["anstoss"], "anstoss_iso": c["anstoss_iso"],
                    "heim": c["heim"], "gast": c["gast"], "tipp": label,
                    "quote": c["quoten"][t["markt"]],  # Quote immer aus den API-Daten, nie von der KI
                    "kurz": analyse["kurz"], "treffer": None, "fakten": fakten,
                    "analyse": {k: analyse[k] for k in ("form", "direktvergleich", "personal", "risiko", "fazit")}})
    return out


def pruefe(markt, h, a):
    return {"home": h > a, "draw": h == a, "away": a > h,
            "btts": h > 0 and a > 0, "over25": h + a > 2}[markt]


def lade(p):
    with open(p, encoding="utf-8") as fh:
        return json.load(fh)


def speichere(p, d):
    with open(p, "w", encoding="utf-8") as fh:
        json.dump(d, fh, ensure_ascii=False, indent=1)


def offen(d, today):
    return d["datum"] < today and any(k.get("treffer") is None and "fixture_id" in k for k in d["kombi"])


def loese(d):
    """Trägt für einen Schein nach, ob die Tipps getroffen haben (verändert d)."""
    ids = [k["fixture_id"] for k in d["kombi"] if k.get("treffer") is None and "fixture_id" in k]
    if not ids:
        return
    res = {f["fixture"]["id"]: f for f in api("fixtures", ids="-".join(map(str, ids)))}
    for k in d["kombi"]:
        f = res.get(k.get("fixture_id"))
        if not f or k.get("treffer") is not None:
            continue
        st = f["fixture"]["status"]["short"]
        if st in ("FT", "AET", "PEN"):
            ft = f["score"]["fulltime"]
            k["treffer"] = pruefe(k["markt"], ft["home"], ft["away"])
            k["ergebnis"] = f'{ft["home"]}:{ft["away"]}'
        elif st in ("PST", "CANC", "ABD", "AWD", "WO"):
            k["treffer"] = "void"


def ergebnisse(today):
    todo = []
    for p in sorted(glob.glob("archiv/20*.json")):
        d = lade(p)
        if offen(d, today):
            todo.append((p, d))
    for p, d in todo[-10:]:
        loese(d)
        speichere(p, d)


def rechne(scheine, today):
    verlauf, s_all, s_ok, e_all, e_ok = [], 0, 0, 0, 0
    for d in scheine[-30:]:
        legs = [k.get("treffer") for k in d["kombi"] if "fixture_id" in k]
        if not legs or d["datum"] >= today:
            continue
        e_all += sum(1 for t in legs if t is True or t is False)
        e_ok += sum(1 for t in legs if t is True)
        if any(t is False for t in legs):
            status = "verloren"
        elif any(t is None for t in legs):
            status = "offen"
        elif "void" in legs:
            status = "ungueltig"
        else:
            status = "gewonnen"
        if status in ("gewonnen", "verloren"):
            s_all += 1
            s_ok += status == "gewonnen"
        verlauf.append({"datum": d["datum"], "status": status})
    return {"stand": today, "scheine": s_all, "scheine_treffer": s_ok,
            "tipps": e_all, "tipps_treffer": e_ok, "verlauf": verlauf[-14:]}


def bilanz(today):
    scheine = [lade(p) for p in sorted(glob.glob("archiv/20*.json"))]
    speichere("archiv/bilanz.json", rechne(scheine, today))


# --- Mitglieder-Tipp (liegt in Supabase, nicht im öffentlichen Repository) ---
SB_URL = os.environ.get("SUPABASE_URL", "").strip().rstrip("/")
SB_KEY = os.environ.get("SUPABASE_SERVICE_KEY", "").strip()
ZUSATZ_M = (" Zusatz für diese Anfrage: Das ist eine Außenseiter-Kombi. Wähle Märkte mit höherer Quote "
            "(bevorzugt ab etwa 2,0), aber nur, wenn die Datenlage sie stützt; sonst den am besten durch "
            "die Daten gestützten Markt. Nenne im Feld 'risiko' offen, warum dieser Tipp riskanter ist.")


def sb(method, path, headers=None, **kw):
    # Neue Supabase sb_secret_*-Keys sind keine JWTs.
    # Daher ausschließlich im apikey-Header senden, nicht als Bearer-Token.
    hd = {"apikey": SB_KEY, "Content-Type": "application/json"}
    hd.update(headers or {})
    r = requests.request(method, f"{SB_URL}/rest/v1/{path}", headers=hd, timeout=30, **kw)
    r.raise_for_status()
    return r.json() if r.text else None


def mitglieder_ergebnisse(today):
    rows = sb("GET", "member_tips?order=datum.desc&limit=30&select=datum,kombi") or []
    rows.reverse()
    for row in rows:
        if offen(row, today):
            loese(row)
            sb("PATCH", f"member_tips?datum=eq.{row['datum']}", json={"kombi": row["kombi"]})
    sb("POST", "member_bilanz?on_conflict=id", json={"id": 1, "daten": rechne(rows, today)},
       headers={"Prefer": "resolution=merge-duplicates,return=minimal"})


def erstelle(cands, today, n, extra=""):
    # Die KI wählt nur Spiele und Märkte. Alle veröffentlichten Analyse-Texte
    # werden danach deterministisch aus den API-Statistiken erzeugt.
    try:
        tipps = ask_openai(cands, today, "", n, extra)
        kombi = build(tipps, cands, n)
        print(f"Auswahl strukturell geprüft: genau {n} unterschiedliche Spiele; Märkte und Quoten in API-Daten vorhanden.")
        return kombi
    except (ValueError, KeyError, json.JSONDecodeError) as e:
        print("Auswahlprüfung fehlgeschlagen:", e)
        return None


def prediction_sync(today_fixtures):
    """Publishes today's eligible fixtures and settles finished community picks."""
    if not (SB_URL and SB_KEY):
        return
    rows = []
    for f in today_fixtures:
        fixture = f["fixture"]
        status = fixture.get("status", {})
        goals = f.get("goals", {})
        rows.append({
            "fixture_id": fixture["id"],
            "match_date": fixture["date"][:10],
            "kickoff": fixture["date"],
            "league": LEAGUES[f["league"]["id"]],
            "home_team": f["teams"]["home"]["name"],
            "away_team": f["teams"]["away"]["name"],
            "status": status.get("short", "TBD"),
            "home_goals": goals.get("home"),
            "away_goals": goals.get("away"),
        })
    if rows:
        sb("POST", "club_prediction_fixtures?on_conflict=fixture_id", json=rows,
           headers={"Prefer": "resolution=merge-duplicates,return=minimal"})
    terminal = {"FT", "AET", "PEN", "PST", "CANC", "ABD", "AWD", "WO"}
    today_results = []
    for f in today_fixtures:
        fixture = f.get("fixture", {})
        status = fixture.get("status", {}).get("short")
        if status in terminal:
            fulltime = (f.get("score") or {}).get("fulltime") or {}
            today_results.append({
                "fixture_id": fixture.get("id"),
                "status": status,
                "home_goals": fulltime.get("home"),
                "away_goals": fulltime.get("away"),
            })
    if today_results:
        sb("POST", "rpc/club_settle_prediction_fixtures", json={"p_results": today_results})

    # Refresh every not-yet-terminal fixture referenced by the community game.
    pending = sb("GET", "club_prediction_fixtures?select=fixture_id&status=in.(NS,TBD,1H,HT,2H,ET,BT,P,LIVE)&limit=1000") or []
    ids = [int(x["fixture_id"]) for x in pending if x.get("fixture_id")]
    for offset in range(0, len(ids), 20):
        batch = ids[offset:offset + 20]
        if not batch:
            continue
        current = api("fixtures", ids="-".join(map(str, batch)))
        results = []
        for f in current:
            fixture = f.get("fixture", {})
            status = fixture.get("status", {}).get("short")
            if status not in terminal:
                continue
            goals = f.get("score", {}).get("fulltime") or {}
            results.append({
                "fixture_id": fixture.get("id"),
                "status": status,
                "home_goals": goals.get("home"),
                "away_goals": goals.get("away"),
            })
        if results:
            sb("POST", "rpc/club_settle_prediction_fixtures", json={"p_results": results})
    print("Prediction League: Fixtures synchronisiert und verfügbare Endergebnisse ausgewertet.")


def main():
    today = dt.datetime.now(ZoneInfo(TZ)).date().isoformat()
    os.makedirs("archiv", exist_ok=True)
    if not os.path.exists("tips.json"):
        speichere("tips.json", {"datum": "", "kombi": []})
    try:
        ergebnisse(today)
        bilanz(today)
        if SB_URL and SB_KEY:
            mitglieder_ergebnisse(today)
    except Exception as e:  # Bilanz darf den Tagesschein nie verhindern
        print("Bilanz-Fehler:", e)

    alle = api("fixtures", date=today, timezone=TZ)
    print("Spiele laut API heute:", len(alle))
    liga_spiele = [f for f in alle if f["league"]["id"] in LEAGUES]
    liga_spiele.sort(key=lambda f: (f["fixture"]["timestamp"], list(LEAGUES).index(f["league"]["id"])))
    snapshot = []
    for f in liga_spiele:
        fixture = f["fixture"]
        status = fixture.get("status", {})
        goals = f.get("goals", {})
        snapshot.append({
            "fixture_id": fixture["id"],
            "datum": fixture["date"],
            "anstoss": dt.datetime.fromisoformat(fixture["date"]).strftime("%H:%M"),
            "liga": LEAGUES[f["league"]["id"]],
            "land": f["league"].get("country", ""),
            "heim": f["teams"]["home"]["name"],
            "gast": f["teams"]["away"]["name"],
            "status": status.get("short", "TBD"),
            "status_text": status.get("long", "Noch nicht terminiert"),
            "minute": status.get("elapsed"),
            "tore_heim": goals.get("home"),
            "tore_gast": goals.get("away"),
        })
    speichere("spiele.json", {
        "datum": today,
        "stand": dt.datetime.now(ZoneInfo(TZ)).isoformat(timespec="minutes"),
        "quelle": "API-Football",
        "spiele": snapshot,
    })
    try:
        prediction_sync(liga_spiele)
    except Exception as e:
        print("Prediction-League-Sync fehlgeschlagen:", e)
    fixtures = [f for f in liga_spiele if f["fixture"]["status"]["short"] == "NS"]
    print("Spiele in den eingestellten Ligen:", len(liga_spiele))
    print("Davon noch nicht gestartet:", len(fixtures))
    cands = []
    for f in fixtures:
        if len(cands) >= MAX_CAND:
            break
        c = candidate(f)
        print(f["teams"]["home"]["name"], "-", f["teams"]["away"]["name"], "Quoten:", "ja" if c else "nein")
        if c:
            cands.append(c)
    # Mitglieder-Tipp zuerst und unabhängig vom öffentlichen Schein versuchen.
    # Ein fehlgeschlagener öffentlicher Faktencheck darf den Mitglieder-Tipp nicht blockieren.
    public_kombi = None
    if len(cands) >= 3:
        public_kombi = erstelle(cands, today, 3)
        if public_kombi:
            data = {"datum": today, "kombi": public_kombi}
            speichere("tips.json", data)
            speichere(f"archiv/{today}.json", data)
            print("Öffentlicher Tipp gespeichert:",
                  [k["heim"] + " - " + k["gast"] for k in public_kombi])
        else:
            print("Öffentlicher Tipp heute nicht veröffentlicht (Faktencheck nicht bestanden).")
    else:
        print(f"Nur {len(cands)} Spiele mit Quoten heute – öffentlicher 3er-Schein nicht möglich.")

    if not (SB_URL and SB_KEY):
        print("Mitglieder-Tipp übersprungen: Supabase-Zugangsdaten fehlen.")
        return
    if len(cands) < 2:
        print("Mitglieder-Tipp heute nicht möglich: weniger als zwei Spiele mit Quoten.")
        return

    try:
        belegt = {k["fixture_id"] for k in public_kombi} if public_kombi else set()
        rest = [c for c in cands if c["fixture_id"] not in belegt]
        # Möglichst andere Spiele als im öffentlichen Schein verwenden.
        # Wenn dafür weniger als zwei Kandidaten übrig sind, den geprüften Gesamtpool nutzen.
        pool_mitglieder = rest if len(rest) >= 2 else cands
        if pool_mitglieder is cands:
            print("Hinweis: Mitglieder-Tipp nutzt den vollständigen geprüften Kandidatenpool.")
        m = erstelle(pool_mitglieder, today, 2, ZUSATZ_M)
        if m:
            sb("POST", "member_tips?on_conflict=datum", json={"datum": today, "kombi": m},
               headers={"Prefer": "resolution=merge-duplicates,return=minimal"})
            print("Mitglieder-Tipp gespeichert.")
        else:
            print("Kein Mitglieder-Tipp heute (Faktencheck nicht bestanden).")
    except requests.RequestException as e:
        print("Supabase-Fehler beim Mitglieder-Tipp:", e)


if __name__ == "__main__":
    main()