---
name: plan
description: Analysiert eine MrBet-Aufgabe und erstellt einen umsetzbaren Entwicklungsplan ohne Dateien zu verändern.
disable-model-invocation: true
---
Analysiere die angegebene Aufgabe: $ARGUMENTS

1. Lies CLAUDE.md und prüfe git status, Branch und relevante Dateien.
2. Beschreibe den Ist-Zustand und die betroffenen Komponenten.
3. Liste konkrete Änderungen in sinnvoller Reihenfolge.
4. Definiere Akzeptanzkriterien und Tests.
5. Markiere Risiken, externe Kosten, API-/Secret-Bedarf und mögliche Auswirkungen auf Live-Daten.
6. Nenne offene Entscheidungen, die Ray freigeben muss.

Ändere keine Dateien, erstelle keine Commits und pushe nichts. Warte auf Freigabe des Plans.
