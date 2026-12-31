# Leafglide

Lies Markdown auf dem Mac und drücke im Finder die Leertaste für eine Vorschau.

[Website](https://leafglide.app/de/) · [Für macOS laden](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Benutzerhandbuch](../Resources/de.lproj/Guide.md) · [Weitere Sprachen](../README.md#languages)

## Installation

Leafglide ist eine native Lese-App für Markdown ab macOS 14. Du kannst lokale Dateien direkt schreibgeschützt öffnen, ohne Konto oder Import. Das gleiche Installationspaket funktioniert auf Macs mit Apple-Chip und auf Intel-Macs.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Öffne die DMG-Datei und ziehe Leafglide in den Ordner „Programme“. Starte die App einmal von dort.

Unter **Leafglide → Standard-App und Übersicht…** kannst du die App für den Doppelklick und die Vorschau im Finder unabhängig voneinander einrichten.

## Lesen und suchen

| Aktion | Kurzbefehl |
| --- | --- |
| Dateien öffnen | `⌘O` |
| Ordner öffnen | `⇧⌘O` |
| Dateinamen und Inhalte im Ordner durchsuchen | `⇧⌘F` |

![Leafglide zeigt Beobachtungsnotizen mit Gliederung, Tabelle und Swift-Code](reading.png)

[Notizen aus dem Bildschirmfoto](山间观星笔记.md)

Wechsle mit `⌘/` zwischen Leseansicht und Quelltext. Lies Fußnoten, Formeln und Mermaid-Diagramme. Scrolle in breiten Tabellen seitwärts und kopiere einzelne Zellen oder ganze Tabellen.

Öffne die Datei mit `⇧⌘E` in deinem Editor. Nach dem Sichern lädt Leafglide das Dokument neu und versucht, deine Leseposition beizubehalten. Den lokalen Verlauf kannst du in den Einstellungen löschen.

Drücke `⌘,` und wähle **Allgemein → Sprache**, um die Sprache zu ändern. Die Anleitung findest du unter **Hilfe → Benutzerhandbuch**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** Die App lädt große UTF-8-Dateien bei Bedarf abschnittsweise. Sehr viele Zeilen oder tiefe Verschachtelungen können die Verarbeitung begrenzen. Die Übersicht lädt große Dateien abschnittsweise und schätzt die Scrollposition. Formeln und Mermaid-Diagramme werden nach Möglichkeit gerendert. Die Darstellung von Tabellen und Codeblöcken kann an Abschnittsgrenzen abweichen.

## Homebrew · Aktualisieren

- **Aktualisieren** · `brew update` → `brew upgrade --cask leafglide`
- **Eine identische Installation aus dem DMG mit Homebrew verwalten** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Aus dem Quellcode bauen

Du benötigst die vollständige Version von Xcode, Node.js, npm und Python 3. Beim ersten Build werden die Abhängigkeiten für [Swift](../Package.resolved) und [npm](../package-lock.json) geladen.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Hilfe und Lizenz

Gib bei einem [Fehlerbericht](https://github.com/haoqiangyu/Leafglide/issues) die macOS-Version, den Prozessor und die Schritte zum Nachstellen an. Entferne persönliche Daten aus Beispielen.

Für Leafglide gilt ausschließlich die [GNU GPL v3.0](../LICENSE). Siehe auch die [Lizenzhinweise](../COPYING.md) und die [Lizenzen der Komponenten und Schriften](../Resources/ThirdParty.json).
