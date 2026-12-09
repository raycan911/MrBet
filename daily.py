"""Tagesschein: holt Fußball-Spiele + Quoten (API-Football), lässt OpenAI einen
Kombischein mit 3 Spielen schreiben, prüft ihn, speichert tips.json + Archiv,
trägt Ergebnisse vergangener Scheine nach und baut archiv/bilanz.json.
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


def match_line(f):
    g = f["goals"]
    return f'{f["teams"]["home"]["name"]} {g["home"]}:{g["away"]} {f["teams"]["away"]["name"]}'


def candidate(f):
    fid = f["fixture"]["id"]
    odds = odds_for(fid)
    if "home" not in odds:
        return None
    hid, aid = f["teams"]["home"]["id"], f["teams"]["away"]["id"]
    inj = [f'{i["player"]["name"]} ({i["team"]["name"]}): {i["player"].get("reason")}'
           for i in api("injuries", fixture=fid)][:10]
    kick = dt.datetime.fromisoformat(f["fixture"]["date"]).strftime("%H:%M")
    return {
        "fixture_id": fid, "liga": LEAGUES[f["league"]["id"]], "anstoss": kick,
        "anstoss_iso": f["fixture"]["date"],
        "heim": f["teams"]["home"]["name"], "gast": f["teams"]["away"]["name"],
        "quoten": odds,
        "form_heim": [match_line(x) for x in api("fixtures", team=hid, last=5)],
        "form_gast": [match_line(x) for x in api("fixtures", team=aid, last=5)],
        "direktvergleich": [match_line(x) for x in api("fixtures/headtohead", h2h=f"{hid}-{aid}", last=5)],
        "verletzungen_gemeldet": inj,
    }


SYSTEM = (
    "Du bist Redakteur einer deutschen Tippseite. Nutze AUSSCHLIESSLICH die gelieferten Daten. "
    "Erfinde keine Fakten, Zahlen, Verletzungen oder Statistiken. Fehlen Daten, schreibe das offen "
    "(z. B. 'keine Verletzungsmeldungen vorliegend'). Wähle genau 3 verschiedene Spiele (fixture_id) "
    "für einen Kombischein. Pro Spiel ein Markt aus: home, draw, away, btts, over25 "
    "(nur Märkte, für die Quoten geliefert wurden). Bevorzuge gute Datenlage und moderate Quoten. "
    "Nüchterner Ton, keine Gewinngarantien. Antworte nur mit JSON: "
    '{"tipps":[{"fixture_id":0,"markt":"home","kurz":"1-2 Sätze","form":"","direktvergleich":"",'
    '"personal":"","risiko":"","fazit":""}]}'
)


def ask_openai(cands, today):
    client = OpenAI()
    resp = client.chat.completions.create(
        model=MODEL, response_format={"type": "json_object"},
        messages=[{"role": "system", "content": SYSTEM},
                  {"role": "user", "content": json.dumps({"datum": today, "spiele": cands}, ensure_ascii=False)}])
    return json.loads(resp.choices[0].message.content)["tipps"]


def build(tipps, cands):
    by_id = {c["fixture_id"]: c for c in cands}
    if len(tipps) != 3 or len({t["fixture_id"] for t in tipps}) != 3:
        raise ValueError("Es müssen genau 3 verschiedene Spiele sein")
    out = []
    for t in tipps:
        c = by_id.get(t["fixture_id"])
        if not c or t["markt"] not in c["quoten"]:
            raise ValueError(f"Ungültiges Spiel oder Markt: {t.get('fixture_id')}/{t.get('markt')}")
        label = {"home": f'Sieg {c["heim"]}', "draw": "Unentschieden", "away": f'Sieg {c["gast"]}',
                 "btts": "Beide Teams treffen", "over25": "Über 2,5 Tore"}[t["markt"]]
        out.append({"sport": "fussball", "fixture_id": c["fixture_id"], "markt": t["markt"],
                    "liga": c["liga"], "anstoss": c["anstoss"], "anstoss_iso": c["anstoss_iso"],
                    "heim": c["heim"], "gast": c["gast"], "tipp": label,
                    "quote": c["quoten"][t["markt"]],  # Quote immer aus den API-Daten, nie von der KI
                    "kurz": t["kurz"], "treffer": None,
                    "analyse": {k: t.get(k, "") for k in ("form", "direktvergleich", "personal", "risiko", "fazit")}})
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


def ergebnisse(today):
    """Trägt für vergangene Scheine nach, ob die Tipps getroffen haben."""
    todo = []
    for p in sorted(glob.glob("archiv/20*.json")):
        d = lade(p)
        if d["datum"] < today and any(k.get("treffer") is None and "fixture_id" in k for k in d["kombi"]):
            todo.append((p, d))
    for p, d in todo[-10:]:
        ids = [k["fixture_id"] for k in d["kombi"] if k.get("treffer") is None and "fixture_id" in k]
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
        speichere(p, d)


def bilanz(today):
    verlauf, s_all, s_ok, e_all, e_ok = [], 0, 0, 0, 0
    for p in sorted(glob.glob("archiv/20*.json"))[-30:]:
        d = lade(p)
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
    speichere("archiv/bilanz.json", {"stand": today, "scheine": s_all, "scheine_treffer": s_ok,
                                     "tipps": e_all, "tipps_treffer": e_ok, "verlauf": verlauf[-14:]})


def main():
    today = dt.datetime.now(ZoneInfo(TZ)).date().isoformat()
    os.makedirs("archiv", exist_ok=True)
    if not os.path.exists("tips.json"):
        speichere("tips.json", {"datum": "", "kombi": []})
    try:
        ergebnisse(today)
        bilanz(today)
    except Exception as e:  # Bilanz darf den Tagesschein nie verhindern
        print("Bilanz-Fehler:", e)

    alle = api("fixtures", date=today, timezone=TZ)
    print("Spiele laut API heute:", len(alle))
    fixtures = [f for f in alle
                if f["league"]["id"] in LEAGUES and f["fixture"]["status"]["short"] == "NS"]
    print("Davon in den eingestellten Ligen, noch nicht gestartet:", len(fixtures))
    fixtures.sort(key=lambda f: list(LEAGUES).index(f["league"]["id"]))
    cands = []
    for f in fixtures:
        if len(cands) >= MAX_CAND:
            break
        c = candidate(f)
        print(f["teams"]["home"]["name"], "-", f["teams"]["away"]["name"], "Quoten:", "ja" if c else "nein")
        if c:
            cands.append(c)
    if len(cands) < 3:
        print(f"Nur {len(cands)} Spiele mit Quoten heute – kein neuer Schein, tips.json bleibt unverändert.")
        return
    kombi = None
    for _ in range(2):
        try:
            kombi = build(ask_openai(cands, today), cands)
            break
        except (ValueError, KeyError, json.JSONDecodeError) as e:
            print("Prüfung fehlgeschlagen:", e)
    if not kombi:
        sys.exit("KI-Antwort nach 2 Versuchen ungültig – tips.json bleibt unverändert.")
    data = {"datum": today, "kombi": kombi}
    speichere("tips.json", data)
    speichere(f"archiv/{today}.json", data)
    print("Fertig:", [k["heim"] + " - " + k["gast"] for k in kombi])


if __name__ == "__main__":
    main()
