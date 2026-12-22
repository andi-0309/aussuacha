# aussuacha · Handbuch

[Projektseite](../README.md) · [Tastatur](#tastatur) · [Bildkontrolle](#bildkontrolle) · [XMP und Adobe](#xmp-und-adobe) · [Datenschutz](#datenschutz)

## Die erste Sichtung

1. Öffne mit **⌘O** einen Bilderordner. Die App liest die Unterordner mit ein und zeigt die Vorschläge nach und nach an.
2. Prüfe das sichtbare Foto. Unter dem Bild stehen **deine aktuelle Bewertung** und der **blaue KI-Vorschlag** nebeneinander.
3. Übernimm den Vorschlag mit **Return** oder vergib mit **0 bis 5** selbst Sterne. Mit **↑** und **↓** blätterst du ohne Bewertung.
4. Klicke oben auf **1 ★**, um nur die Aufnahmen mit genau einem Stern zu sehen. Ein weiterer Klick hebt den Filter auf.

Sterne und Farben werden sofort in Begleitdateien gespeichert. Du kannst die App nach dem letzten Speichervorgang schließen. Einen separaten Abschluss gibt es nicht.

> [!IMPORTANT]
> **Return kann eine bestehende Bewertung ersetzen**, auch durch null Sterne. Mit **⌘Z** nimmst du die letzte Änderung zurück. Für den ersten Austausch mit einem Bildbearbeitungsprogramm empfiehlt sich ein kleiner Ordner mit Kopien.

### Empfehlungen lesen

Die goldenen Sterne im Filmstreifen zeigen die gespeicherte Bewertung. Das farbige Feld unter der Vorschau zeigt eine unabhängige Empfehlung.

| Anzeige | Bedeutung | Wert bei Return |
|---|---|---|
| Grüner Haken ✓ | Zum Behalten empfohlen | 1 Stern |
| Hellgrüne 7–9 | Gute Alternative, 9 liegt am nächsten an der Auswahl | 0 Sterne |
| Gelbe 3–6 | Weitere Alternative | 0 Sterne |
| Rote 0–2 | Deutliche Qualitätsbedenken | 0 Sterne |
| Graue Punkte … | Vorschlag steht noch aus | Keine Änderung |

Die Zahlen helfen beim Vergleich desselben Motivs. Sie geben keine Wahrscheinlichkeit an. Die zweite Hälfte des Felds fasst die [Gesichtsbewertung](#bildkontrolle) zusammen, sofern eine Messung vorliegt.

Die KI berücksichtigt unter anderem Motivschärfe, Licht, Ausdruck und Bildaufbau. Je Motiv kann sie bis zu zwei Aufnahmen empfehlen. Eine schwache Serie kann ohne Empfehlung bleiben. Die Position innerhalb der Serie fließt weder in die Bewertung noch ins Lernen ein. Es gibt keine feste Auswahlquote. Wenn die Analyse weitere Bilder findet, können sich Vorschläge ändern. Deine gespeicherten Sterne bleiben erhalten.

### Entscheiden und weiterblättern

Standardmäßig bleibt das Bild nach der Bewertung geöffnet. Unter **Sichtung → Nach Bewertung weiterschalten** aktivierst du den automatischen Wechsel für Return, die Sterntasten und X. Fällt ein bewertetes Bild aus dem aktuellen Filter, bleibt es bis zum Bildwechsel sichtbar. Während die App schreibt, ignoriert sie weitere Bewertungstasten.

**X** lehnt bei einem noch unbewerteten Bild den sichtbaren Vorschlag ab. Diese Entscheidung bleibt lokal und setzt keine Ablehnungsmarkierung in Adobe. **K** wechselt zum nächsten Foto und nimmt ein noch unbewertetes Bild vom Lernen aus. Zum Speichern von null Sternen drücke **0**.

## Tastatur

| Tasten | Aktion |
|---|---|
| ⌘O · ⌘R | Ordner öffnen · neu einlesen |
| ↑ ↓ · ← → | Bild wechseln · Serie wechseln, im Zoom den Ausschnitt wechseln |
| ⌘↑ ⌘↓ | Innerhalb der Serie blättern |
| B | Zum sichtbaren Serienfavoriten und zurück |
| Return oder Enter | Sichtbaren KI-Vorschlag übernehmen |
| 0 · 1 · 2 · 3 | Keine Auswahl · behalten · zusätzlich Schwarzweiß · Highlight |
| 4 · 5 | Vier oder fünf Sterne vergeben |
| X · K | Vorschlag ablehnen · überspringen |
| 6 · 7 · 8 · 9 · P | Rot · Gelb · Grün · Blau · Lila |
| ⌘0 oder dieselbe Farbtaste erneut | Farbe entfernen |
| Leertaste · Z | Am Motiv oder in der Bildmitte zoomen. Leertaste halten für einen kurzen Blick |
| + · − · E | Vergrößern · verkleinern · einpassen |
| F · Y | Vollbild · Filmstreifen umschalten |
| . · ⌘. | Nahaufnahmen · verschiebbaren Seitenausschnitt umschalten |
| ⌥+ · ⌥− | Rechte Leiste verbreitern · verschmälern |
| A · J | Automatische Belichtung · Lichterwarnung umschalten |
| V halten | Ohne Belichtungskorrektur und Lichtermaske vergleichen |
| T · ⌘Klick · ⇧Klick · ⇧⌘Klick | Markierung wechseln · Auswahl ergänzen · Bereich markieren · Serie markieren |
| ⌘A | Alle sichtbaren Bilder markieren |
| U | Kamera anhand eines Uhrfotos abgleichen |
| ⌘Z · ⇧⌘Z | Letzte Änderung rückgängig machen · wiederholen |
| ⌘, | Persönliche Auswahl und Einstellungen öffnen |

Zwei und drei Sterne erleichtern die Planung der Nachbearbeitung. Du entscheidest später selbst, welche Fotos du entwickelst und verschickst.

## Ordner und Serien

**Formate.** Die App sucht nach NEF, RAF, CR2, CR3, ARW, DNG, JPEG, HEIC und TIFF. Ob ein RAW in voller Auflösung lesbar ist, hängt von der Kamera und der RAW-Unterstützung deiner macOS-Version ab. Versteckte Dateien, verknüpfte Bilder, macOS-Pakete und Lightroom-Kataloge samt Vorschauen und Smart-Vorschauen bleiben außen vor.

**Neue Aufnahmen.** Klicke auf „Neu einlesen“ oder drücke **⌘R**. Falls Bilder fehlen, prüfe die Filter und die Leserechte der Unterordner. Die Zähler bei Sternen und Farben beziehen sich auf den gesamten eingelesenen Ordner. Der Filter für null Sterne umfasst auch unbewertete Bilder. Eine externe Ablehnung mit dem Wert −1 zählt separat.

**Reihenfolge.** In der oberen Leiste kannst du nach Sternen, Farbe und Kamera filtern sowie nach Aufnahmezeit, Dateiname, Kamera, Bewertung, Farbe, Vorschlag oder Serienfavorit sortieren. Der gebogene Pfeil neben der Sortierung setzt Filter und Reihenfolge zurück.

**Filmstreifen.** Ein blauer Rahmen kennzeichnet das aktuelle Bild. Ein Strich verbindet die Aufnahmen einer Serie, zusätzlicher Abstand trennt die Gruppen. Ziehe die rechte Kante des Filmstreifens, um die Vorschauen zu vergrößern. Ein Doppelklick stellt die Standardbreite wieder her. Über das Kontextmenü kannst du ein Bild aus einer Serie lösen. Im Menü **…** kannst du markierte Bilder verbinden, Serien auflösen oder die automatische Gruppierung wiederherstellen.

**Stapel.** Unter **… → Vorschläge übernehmen** wählst du die aktuelle Serie, die Markierung oder die sichtbare Auswahl. Prüfe die Liste vor dem Speichern. Eine Serie oder Markierung kann ausgefilterte Aufnahmen enthalten. Bereits gesetzte Sterne, lokal bestätigte Nullen, Ablehnungen und Bilder mit Fehlern oder ohne Vorschlag bleiben ausgenommen. Eine von außen eingelesene Null ohne lokale Bestätigung gilt als offen.

### Kamerauhren abgleichen

Wenn du bei der Aufnahme mit jeder Kamera dieselbe Referenzuhr fotografiert hast, kannst du die Reihenfolge der Bilder korrigieren.

1. Öffne das Uhrfoto der ersten Kamera und drücke **U**.
2. Gib die abgebildete Uhrzeit in sechs Ziffern ein, etwa `143215` für 14:32:15. Prüfe das Datum, insbesondere bei Aufnahmen um Mitternacht.
3. Prüfe Kamera, Anzahl und Zeitversatz. Bei mehreren Kameras gleichen Typs ohne Seriennummer markiere die passenden Aufnahmen vor dem Aufruf und wähle **Nur Markierung**.
4. Sichere die Korrektur in XMP und wiederhole den Vorgang für die nächste Kamera.

Jede Korrektur geht von der ursprünglichen EXIF-Zeit aus. Die App rechnet mit der lokalen Kamerazeit ohne automatische Sommerzeitumstellung. Bilder ohne EXIF-Zeit bleiben ausgenommen. **⌘Z** nimmt eine Kamerakorrektur als eine Aktion zurück.

## Bildkontrolle

Die Bildinfo bleibt in der unteren Leiste neben Farbmarkierung und Bewertung sichtbar. Dort findest du Kameradaten und Messwerte. Die Oberfläche folgt der hellen oder dunklen Darstellung von macOS.

### Augen, Ausdruck und Schärfe

**Punkt** öffnet die rechte Leiste. Bei erkannten Gesichtern erscheinen Nahaufnahmen, sonst ein verschiebbarer 100-%-Ausschnitt. **⌘.** öffnet den verschiebbaren Ausschnitt direkt. Klicke in eine Gesichtskachel, um die Stelle zu vergrößern. Mit der Maus oder der Minikarte verschiebst du den Ausschnitt. Bei 100 % entspricht ein Bildpixel einem Displaypixel.

| Anzeige am Gesicht | Grün | Gelb | Rot |
|---|---|---|---|
| Zahl für Augenöffnung und Ausdruck | 7–9 | 3–6 | 0–2 |
| Bogen für Schärfe, besonders an den Augen | 5–9 | 3–4 | 0–2 |

Zeige auf ein Gesicht, um beide Werte zu lesen. Ein Lächeln kann trotz unscharfer Augen eine hohe Ausdrucksnote erhalten. Für den Sternvorschlag zählt die Schärfe mit. Grau kennzeichnet eine fehlende Messung.

Bei einem Profil genügt ein verlässlich messbares Auge. Ein verdecktes Auge gibt keinen Abzug. Das Gesichtssymbol im Filmstreifen zeigt den Mittelwert der beurteilbaren Gesichter. Bei Gruppen kann ein Blinzeln im Mittelwert untergehen. Kontrolliere die Einzelmarkierungen, besonders bei Brillenreflexen, kleinen Gesichtern und stark gedrehten Köpfen.

### Belichtung, Lichter und Rauschen

- **A** korrigiert die Vorschau automatisch zwischen −1,5 und +3,0 EV. Halte **V** für den direkten Vergleich. Die Korrektur verändert weder das Original noch die XMP-Entwicklungswerte.
- **J** markiert sehr helle Flächen. Rot zeigt sie vor der Korrektur, Orange zeigt zusätzliche Stellen nach dem Aufhellen. Bei RAWs erscheint der automatische Hinweis ab 0,3 % betroffener Bildfläche. Die Maske zeigt auch kleinere Stellen. Wie viele Details aus dem RAW wiederherstellbar sind, lässt sich daraus nicht sicher ableiten.
- **Rauschen σ** schätzt die Streuung in gleichmäßigen Bildbereichen bei voller Auflösung. Angezeigt wird der höhere Wert aus Helligkeits- und Farbrauschen. Ab σ 5 auf der Skala von 0 bis 255 warnt die App. Bei zu wenig geeigneten Flächen fehlt die Messung. Die separaten Hinweise ab ISO 3200 oder einer Belichtungskorrektur von mindestens 1,5 EV in beide Richtungen beruhen auf den Aufnahme- und Korrekturwerten.

Für unterstützte RAWs verwenden Hauptbild und Nahaufnahmen dieselbe Entwicklung wie die 100-%-Ansicht. Die App bereitet in der gefilterten Reihenfolge bis zu drei Nachbarn je Richtung vor. Beim ersten Öffnen, nach schnellen Sprüngen oder nach einem Wechsel von A oder J kann es kurz dauern, bis die passende Vorschau bereitsteht. Miniaturen und Ersatzvorschauen können vom eingebetteten Kamera-JPEG stammen. Adobe-Profile und Entwicklungseinstellungen aus XMP werden nicht nachgebildet.

## XMP und Adobe

aussuacha speichert Sterne, Farbtexte und Zeitkorrekturen in separaten XMP-Dateien neben den Fotos. Die App ändert, verschiebt oder löscht keine Originale. Farb- und Sterneangaben liest sie aus den Begleitdateien. In die Bilddatei eingebettete Bewertungen bleiben unberücksichtigt.

Bei RAWs ersetzt die Endung `.xmp` normalerweise die Bildendung. Bei JPEG, HEIC und TIFF hängt die App `.xmp` an den vollständigen Dateinamen an. Eindeutig zugeordnete vorhandene Begleitdateien verwendet sie weiter. Kopiere oder verschiebe Fotos immer zusammen mit ihren Begleitdateien.

> [!WARNING]
> Sichere vor dem Wechsel zwischen Programmen deinen Katalog und noch ungesicherte Bearbeitungen. Das Einlesen externer Metadaten kann Änderungen im Katalog ersetzen. Vermeide gleichzeitiges Schreiben aus mehreren Programmen.

- **Lightroom Classic.** Soll der Katalogstand als Ausgangspunkt dienen, schreibe die aktuellen Metadaten vor der Sichtung mit **⌘S** in die Dateien. Lies den Ordner in aussuacha mit **⌘R** ein. Nach der Sichtung wähle in Lightroom Classic die betreffenden Aufnahmen und dann **Metadaten → Metadaten aus Dateien lesen**.
- **Bridge.** Aktualisiere die Ansicht bei Bedarf mit **F5**. Nach Änderungen in Bridge drücke in aussuacha **⌘R**.
- **JPEG und DNG.** Der Austausch über separate XMP-Dateien ist hier unzuverlässig. Adobe-Programme können Metadaten direkt in die Bilddatei schreiben. Arbeite bei diesen Formaten mit Kopien, wenn du unveränderte Originale brauchst.
- **Farben.** Die Beschriftung muss in allen Programmen übereinstimmen. Unter **⌘, → Farbbezeichnungen für XMP** kannst du die Texte für künftige Markierungen anpassen. Übliche Bezeichnungen für Grün sind „Genehmigt“ und „Grün“.

### Wenn das Speichern stockt

Bei einer mehrdeutigen Zuordnung, ungültigen XMP-Daten oder zwischenzeitlichen Änderungen blockiert die App das Schreiben. Sichere die betroffenen Dateien und prüfe sie, bevor du mit **⌘R** neu einliest und die Entscheidung wiederholst. Bei einem vorübergehenden Schreibfehler prüfe Zugriffsrechte und Speicherplatz und wähle „Erneut versuchen“.

Die letzten 150 Aktionen lassen sich innerhalb des geöffneten Ordners zurücknehmen. Ein Ordnerwechsel, Neustart, Leeren des Caches oder Zurücksetzen des Lernmodells beendet den Verlauf. Das gilt auch beim erneuten Einlesen extern geänderter Dateien aus diesem Verlauf.

## Datenschutz

Bildanalyse und persönliches Lernen laufen lokal auf dem Mac. Die App benötigt kein Konto und überträgt keine Bilder an einen Analysedienst. Wenn du Ordner über einen Cloud-Dienst synchronisierst, gelten dessen Einstellungen auch für die dort gespeicherten Begleitdateien.

**Wann lernt die App?** Sobald du mindestens 95 % der lesbaren Bilder im Hauptfenster gesehen hast und die Analyse fertig ist, aktualisiert sich das Modell nach einer kurzen Pause oder beim Verlassen des Ordners. Miniaturen und vorgeladene Bilder zählen nicht. Wenn bereits eine Auswahl vorliegt, berücksichtigt das Modell auch angesehene, ungewählte Bilder mit geringem Gewicht. Ungesehene, fehlerhafte und mit K übersprungene Aufnahmen bleiben außen vor. Das Lernen selbst vergibt keine Sterne.

**Was bleibt gespeichert?** Unter **⌘,** findest du den Lernbericht. Wenn du „Persönliche Vorschläge“ ausschaltest, siehst du die allgemeine Empfehlung. Das lokale Modell lernt weiter. „Lernmodell zurücksetzen“ löscht die lokalen Trainingsentscheidungen, Ablehnungen und Messwerte. Die Sterne in XMP bleiben erhalten.

| Ort | Inhalt |
|---|---|
| Im Bilderordner neben den Aufnahmen | XMP-Begleitdateien |
| `~/Library/Application Support/Lichtwahl` | Lokale Entscheidungen, Lernmerkmale, Serienkorrekturen und Protokoll für die Wiederherstellung von Schreibvorgängen |
| `~/Library/Caches/de.lichtwahl.local/v2` | Bildvorschauen und Analysedaten |

Die internen Pfade bleiben aus Kompatibilitätsgründen erhalten. **⌘, → Cache leeren** gibt Speicherplatz frei und erhält deine gelernten Vorlieben. Die App baut die Vorschauen bei Bedarf neu auf.
