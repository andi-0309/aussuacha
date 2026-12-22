# An aussuacha mitarbeiten

Ein gutes [Ticket](https://github.com/andi-0309/aussuacha/issues/new/choose) beschreibt eine konkrete Aufnahmesituation, die Versionen von App und macOS sowie den kürzesten Weg zum Fehler. Issues und Pull Requests sind öffentlich. Verwende für Beispiele selbst erstellte Testdaten ohne private Metadaten.

## Entwicklung

- Einstieg und Tastaturbelegung liegen in `Sources/aussuacha/AussuachaApp.swift`. `Session.swift` und `Actions.swift` koordinieren Sichtung, Auswahl und Rücknahme.
- `Viewer.swift`, `Workspace.swift` und `PhotoNotes.swift` verbinden die sichtbare Aufnahme mit der Bewertungsleiste. Beim Blättern müssen die Messwerte zum aktuellen Foto gehören.
- `Imaging.swift`, `FaceDetection.swift` und `EyeSharpness.swift` liefern lokale Messwerte. `Learning.swift` und `AutomaticLearning.swift` enthalten die persönlichen Vorschläge.
- Änderungen an Begleitdateien laufen über `XMPStore`. Bilddateien sind schreibgeschützt zu behandeln. Übe mit temporären Kopien.

Beschränke jeden Pull Request auf eine nachvollziehbare Änderung. Ergänze einen Regressionstest, wenn du einen Fehler behebst. Die Testfunktionen sind im Einstiegspunkt unter `--self-test` registriert. Führe `./bauen.sh test` und `./bauen.sh` aus. Bei Änderungen der Ansicht prüfe zusätzlich schmale und breite Fenster, Tastaturbedienung sowie beide Farbschemata.

## Veröffentlichung

Die Versionsnummer in `Tools/Info.plist` und die Datei `docs/releases/<Version>.md` gehören zusammen. Der Workflow für Versions-Tags prüft beide Angaben vor dem Build. Ein Tag der Form `v1.7.2` löst die Veröffentlichung von DMG und SHA-256-Datei aus. Lokale Einstellungen, Bilderordner und persönliche Modelle gehören nie in den Build.
