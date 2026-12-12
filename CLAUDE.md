# MrBet — Projektregeln für Claude Code

## Produktziel
MrBet ist eine deutschsprachige Sportanalyse- und Tipster-Affiliate-Plattform. Die Website zeigt täglich datenbasierte Tipps, nachvollziehbare Analysen, Quoten, eine transparente historische Bilanz und klar gekennzeichnete Affiliate-Links. Ziel ist organisches Wachstum und verantwortungsvolle Monetarisierung, nicht die Darstellung garantierter Gewinne.

## Aktueller Bestand
- `index.html`: statisches Frontend (HTML/CSS/Vanilla JS), ausschließlich Fußball.
- `daily.py`: tägliche Datenbeschaffung und Tippgenerierung. Der aktuelle Implementierungsstand verarbeitet ausschließlich Fußball.
- `tips.json`: vom Generator erzeugte KI-Tipps des Tages.
- `spiele.json`: tägliche Momentaufnahme der Fußballspiele in den hinterlegten Wettbewerben; keine Live-Daten.
- `archiv/`: historische Scheine und Bilanz.
- `.github/workflows/daily.yml`: geplanter GitHub-Actions-Lauf und Commit der Tagesdaten.
- Hosting: GitHub Pages.
- Datenquelle im bestehenden Generator: API-Football.
- KI-Analyse: OpenAI Python SDK.

## Arbeitsweise
1. Beginne jede nicht-triviale Aufgabe mit einer kurzen Bestandsaufnahme und einem konkreten Plan. Bei Änderungen an mehreren Dateien erstelle einen Plan und arbeite anschließend Schritt für Schritt.
2. Arbeite ausschließlich auf einem Feature-Branch. Ändere niemals direkt `main`, pushe niemals direkt nach `main` und merge/deploye niemals ohne ausdrückliche Freigabe des Projektinhabers.
3. Lies vor Änderungen die betroffenen Dateien und prüfe den Git-Status. Überschreibe keine fremden oder uncommitted Änderungen.
4. Halte Änderungen klein, nachvollziehbar und rückwärtskompatibel. Erhalte bestehende Funktionen, sofern die Aufgabe nichts anderes verlangt.
5. Nach jeder Änderung passende Tests ausführen. Bei Python mindestens Syntaxprüfung (`python -m compileall -q daily.py`) und JSON-Validierung für geänderte JSON-Dateien. Keine echten kostenpflichtigen API-Aufrufe in Tests.
6. Prüfe den Diff vor jedem Commit. Erkläre geänderte Dateien, Testergebnisse, bekannte Risiken und offene Punkte.
7. Erstelle für abgeschlossene Arbeit einen Pull Request mit Zusammenfassung und Testnachweisen. Nicht selbst mergen.

## MrBet-spezifische Qualitätsregeln
- Erfinde niemals Spiele, Teams, Quoten, Verletzungen, Statistiken, Ergebnisse, Quellen oder KI-Begründungen.
- Datenlücken müssen sichtbar sein. Wenn Daten nicht verfügbar oder nicht verifiziert sind, keinen Tipp als datenbasiert ausgeben.
- Quoten sind Momentaufnahmen und dürfen nicht als Beweis für die Qualität eines Tipps dargestellt werden.
- Keine Gewinnversprechen, keine sicheren Tipps, keine irreführenden Erfolgsquoten oder erfundenen historischen Bilanzen.
- Bilanzwerte ausschließlich aus tatsächlich abgeschlossenen und nachprüfbaren Ergebnissen berechnen. Offene und void Scheine korrekt ausweisen.
- Affiliate-Links stets als Werbung/Affiliate kennzeichnen. Keine stillen Änderungen an Affiliate-IDs, Partnern oder Trackingparametern.
- Alters- und Glücksspielhinweise sowie Links zu Impressum und Datenschutz nicht entfernen oder verstecken.
- Community-Umfragen, Sport-Quiz und Weekly Race sind aus der aktiven Website-Oberfläche entfernt. Prediction-League-Punkte entstehen ausschließlich durch vollständig richtige Prediction-Scheine; Club-Coins sind davon getrennt und zählen nicht zur Rangliste. Bestehende Race-Datenbankobjekte und historische Migrationen bleiben unangetastet.
- Der Mitgliederbereich ist in `index.html` integriert. Usernames werden einmalig über `club_set_username` festgelegt und serverseitig unveränderlich gespeichert; niemals eine editierbare Username-Funktion ergänzen.
- MrBet ist auf Fußball beschränkt. Keine anderen Sportarten in Navigation, Filtern, Datenbeschaffung oder Tipps anbieten.
- Behandle externe API-Antworten und KI-Ausgaben als nicht vertrauenswürdige Daten und validiere sie serverseitig, bevor sie veröffentlicht werden.

## Sicherheit
- Niemals API-Schlüssel, Tokens, Passwörter oder personenbezogene Daten in den Code, Logs, Commits oder Pull Requests schreiben.
- Secrets ausschließlich über GitHub Actions Secrets bzw. lokale Umgebungsvariablen beziehen.
- Keine Secrets ausgeben oder ihren Inhalt prüfen/anzeigen.
- Keine Abhängigkeiten, APIs, kostenpflichtigen Dienste, Domains, Affiliate-Links oder Produktionskonfigurationen ohne Freigabe hinzufügen/ändern.
- Keine Daten löschen oder historische Bilanzdaten rückwirkend verändern, ohne vorherige Freigabe.

## Test-/Verifikationsbefehle
```bash
python -m compileall -q daily.py
python -m json.tool tips.json >/dev/null
python -m json.tool archiv/bilanz.json >/dev/null  # falls vorhanden
git diff --check
git status --short
```
Für Frontend-Änderungen zusätzlich Browserprüfung auf Mobile und Desktop verlangen. Wenn kein Browser-Test verfügbar ist, dies ausdrücklich als nicht ausgeführt angeben.

## Definition of Done
- Aufgabe und Akzeptanzkriterien erfüllt.
- Keine erfundenen Daten oder unbelegten Aussagen.
- Relevante Tests ausgeführt und Ergebnis dokumentiert.
- Diff geprüft; keine Secrets oder unbeabsichtigten Dateien.
- Feature-Branch und Pull Request erstellt.
- Keine Änderung an `main` ohne ausdrückliche Freigabe.
