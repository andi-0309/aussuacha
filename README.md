![aussuacha – Fotoauswahl für macOS](docs/assets/aussuacha.svg)

<div align="center">

**[Für macOS herunterladen ↓](https://github.com/andi-0309/aussuacha/releases/latest/download/aussuacha.dmg)**   ·   [Versionshinweise](https://github.com/andi-0309/aussuacha/releases/latest)   ·   [Handbuch](docs/Handbuch.md)   ·   [Tastatur](docs/Handbuch.md#tastatur)

[![macOS](https://img.shields.io/badge/macOS-14%2B-185DA9?logo=apple&logoColor=white)](#installation)
[![Architektur](https://img.shields.io/badge/Apple_Silicon-arm64-185DA9)](#installation)
[![Version](https://img.shields.io/github/v/release/andi-0309/aussuacha?label=Release&color=185DA9)](https://github.com/andi-0309/aussuacha/releases/latest)
[![macOS-Tests](https://github.com/andi-0309/aussuacha/actions/workflows/macos.yml/badge.svg?branch=main)](https://github.com/andi-0309/aussuacha/actions/workflows/macos.yml)

</div>

## Welches Bild aus der Serie behältst du?

**aussuacha** gruppiert ähnliche Aufnahmen und schlägt pro Motiv bis zu zwei Bilder vor. Du siehst die Gesichter nebeneinander, prüfst die Schärfe an den Augen und entscheidest mit der Tastatur. Die Analyse läuft auf deinem Mac, auch ohne Internet und ohne Konto.

[![aussuacha mit einer Hochzeitsserie im Filmstreifen, zwei Gesichtsdetails und der Bewertungsleiste mit Kameradaten](docs/assets/sichtung.jpg)](docs/assets/sichtung.jpg)

*Screenshot der App mit KI-generierten Beispielbildern und fiktiven Kameradaten.* [Helle Darstellung ansehen](docs/assets/sichtung-hell.jpg)

## In einer Minute zur ersten Auswahl

1. **Ordner öffnen** mit <kbd>⌘</kbd> <kbd>O</kbd>. Unterordner werden mit durchsucht, Lightroom-Vorschauen ausgelassen.
2. **Vergleichen** mit <kbd>B</kbd>. Wechsle zwischen deiner Aufnahme und dem Serienfavoriten. Die <kbd>Leertaste</kbd> vergrößert das Motiv.
3. **Entscheiden** mit <kbd>↩</kbd> für den angezeigten Vorschlag oder <kbd>0</kbd> bis <kbd>5</kbd> für deine eigene Bewertung. Mit <kbd>↑</kbd> und <kbd>↓</kbd> blätterst du ohne Bewertung.

| Im Bild | Bei der Auswahl |
| --- | --- |
| **Gesichter** | Augenöffnung und Ausdruck haben eine eigene Note. Der Bogen darunter zeigt die Schärfe. Ohne Gesicht lässt sich der Detailausschnitt frei verschieben. |
| **Vorschau** | Die automatische Belichtung hilft beim Vergleichen. Halte <kbd>V</kbd> für das Original. <kbd>J</kbd> markiert helle Bereiche. Rauschen wird in Bilddetails gemessen. |
| **Filmstreifen** | Goldene Sterne zeigen deine Auswahl. Ein grüner Haken empfiehlt einen Stern. Die Zahlen 0 bis 9 ordnen Alternativen ein. |
| **Persönliche Auswahl** | Nach der Sichtung lernt die App lokal aus deinen Entscheidungen. Es gibt keine feste Quote und keinen Bonus für das erste Bild einer Serie. |

**Deine Dateien.** Sterne, Farbmarkierungen und Zeitkorrekturen werden sofort in XMP-Begleitdateien gespeichert. Die Originalbilder bleiben unangetastet. Return kann auch vorhandene Sterne ersetzen. Prüfe den [Austausch mit Lightroom Classic und Bridge](docs/Handbuch.md#xmp-und-adobe) zuerst mit Kopien, insbesondere bei JPEG und DNG.

## Installation

Du brauchst einen Mac mit **Apple Silicon** und **macOS 14 oder neuer**. Die Oberfläche ist deutsch und folgt der hellen oder dunklen Systemeinstellung.

1. Lade [aussuacha.dmg](https://github.com/andi-0309/aussuacha/releases/latest/download/aussuacha.dmg) herunter und öffne das Disk-Image.
2. Ziehe **aussuacha.app** in den Ordner **Programme**. Wirf das Disk-Image aus.
3. Starte die App aus „Programme“. Wenn du bisher Lichtwahl verwendet hast, beende sie vorher. Einstellungen, Cache und lokales Lernmodell werden weiterverwendet.

> [!IMPORTANT]
> Die App ist ad hoc signiert und nicht von Apple notarisiert. Beim ersten Start kann macOS das Öffnen blockieren. Prüfe die Quelle und beachte [Apples Sicherheitshinweise](https://support.apple.com/de-de/102445).

<details>
<summary>Download mit SHA-256 prüfen</summary>

Lade die [Prüfsumme](https://github.com/andi-0309/aussuacha/releases/latest/download/aussuacha.dmg.sha256) aus derselben Version in den Ordner mit dem Disk-Image. Für den Standardordner gilt

```sh
cd ~/Downloads
shasum -a 256 -c aussuacha.dmg.sha256
```

Die Ausgabe `aussuacha.dmg: OK` bestätigt, dass der Download zur veröffentlichten Prüfsumme passt.

</details>

## Selbst bauen

SwiftUI, AppKit, Vision, Core Image und Image I/O. Das Swift-Paket hat keine externen Abhängigkeiten. Installiere auf einem Apple-Silicon-Mac aktuelle Xcode Command Line Tools mit Swift 6 und macOS-SDK.

```sh
git clone https://github.com/andi-0309/aussuacha.git
cd aussuacha
./bauen.sh test
./bauen.sh
open .build/aussuacha.app
```

Mit `./Tools/dmg.sh` erstellst du anschließend ein Disk-Image samt Prüfsumme. Der [macOS-Workflow](.github/workflows/macos.yml) prüft Änderungen und veröffentlicht getaggte Versionen nach den Tests.

**Geprüft für 1.7.2** wurden unter anderem XMP-Konflikte, Rückgängig, lokale Lernentscheidungen, Unterordner, Vorschauen, Belichtung, Rauschen und die Zuordnung der Messwerte beim Bildwechsel. Die Selbsttests erzeugen temporäre Dateien. Die Bildleiste wurde in heller und dunkler Darstellung ab 1.000 Punkten Fensterbreite geprüft. Die RAW-Unterstützung hängt vom Kameramodell und von macOS ab. Spiegelungen, Bewegungsunschärfe und kleine Gesichter können die Messungen beeinflussen.

[Fehler melden oder eine Idee vorschlagen](https://github.com/andi-0309/aussuacha/issues/new/choose) · [Hinweise zur Mitarbeit](CONTRIBUTING.md) · [Datenschutz](docs/Handbuch.md#datenschutz)
