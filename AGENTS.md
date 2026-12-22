# aussuacha

Arbeite im Swift-Paket. Ziel ist eine deutschsprachige Offline-App für Apple Silicon ab macOS 14. Halte den Tastaturweg und die Sichtbarkeit des tatsächlich bestätigten Bilds bei Änderungen intakt.

* Fotos sind ausschließlich Eingaben. Schreibe im Bildordner nur eindeutig zugeordnete XMP-Sidecars über XMPStore. Keine Netzwerkdienste, keine privaten Bildinhalte in Logs oder im Repository. Für Screenshots nur synthetische Beispiele.
* Zeitwerte sind lokale Kamerawerte ohne Sommerzeitumrechnung. Verschiebungen gehen stets vom EXIF-Original aus.
* Blättern schreibt keine Sterne. Lerne bei weitgehend abgeschlossener Sichtung automatisch aus der tatsächlichen Auswahl. Unbestätigte Modellvorschläge, ungesehene und ausdrücklich übersprungene Fotos sind keine Lernziele. Halte Lernspeicher und Cache getrennt.
* Vor einer Auslieferung ./bauen.sh test und ./bauen.sh ausführen. Integrationstests verwenden temporäre, eigene Dateien. Nie vorhandene Shootings oder Adobe-Kataloge für Tests ändern.
* Pro Änderung die betroffenen Dateien separat committen. Grenzen und tatsächlich ausgeführte Tests in README.md pflegen.
