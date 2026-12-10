---
name: review
description: Führt einen kritischen Code- und Produktreview der aktuellen MrBet-Änderungen durch.
disable-model-invocation: true
---
Reviewe die aktuellen Änderungen: $ARGUMENTS

1. Lies CLAUDE.md, git status und den vollständigen Diff gegen den Basisbranch.
2. Suche zuerst nach Blockern: falsche oder erfundene Daten, unsichere Secrets, fehlerhafte Ergebnis-/Bilanzlogik, kaputte Affiliate-Kennzeichnung, entfernte Glücksspielhinweise, Datenverlust und Produktionsrisiken.
3. Prüfe danach Korrektheit, Randfälle, Performance, Mobile-Layout, Barrierefreiheit und Wartbarkeit.
4. Führe passende lokale Tests aus, ohne produktive APIs oder kostenpflichtige Dienste aufzurufen.
5. Liste Findings nach Schweregrad mit Dateipfad und Zeilenangabe. Wenn keine Findings gefunden wurden, sage ausdrücklich, was geprüft und was nicht geprüft wurde.
6. Nimm selbst keine Änderungen vor und merge/deploye nichts.
