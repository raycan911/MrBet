---
name: implement
description: Implementiert eine freigegebene MrBet-Aufgabe auf einem sicheren Feature-Branch und prüft das Ergebnis.
disable-model-invocation: true
---
Implementiere die freigegebene Aufgabe: $ARGUMENTS

1. Lies CLAUDE.md, prüfe git status und stelle sicher, dass du nicht auf main arbeitest.
2. Falls der Arbeitsbaum fremde/uncommitted Änderungen enthält, fasse sie nicht an und frage nach.
3. Implementiere nur den freigegebenen Umfang. Keine ungefragten Produkt-, API-, Kosten- oder Affiliate-Änderungen.
4. Schreibe oder aktualisiere passende Tests. Verwende Mocks/Fixtures; keine echten kostenpflichtigen API-Aufrufe.
5. Führe Syntax-, JSON-, Test- und Diff-Prüfungen aus.
6. Prüfe besonders Datenvalidierung, Zeitzonen, leere API-Antworten, doppelte Fixtures, fehlende Quoten und Fehlerfälle.
7. Berichte genau, was geändert wurde, welche Tests bestanden/fehlgeschlagen sind und was nicht getestet werden konnte.
8. Erstelle nur auf ausdrücklichen Wunsch einen Commit oder Pull Request. Niemals main mergen oder deployen.
