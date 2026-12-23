<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Lies Markdown auf dem Mac und drücke im Finder die Leertaste für eine Vorschau.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Für macOS laden</strong></a> ·
  <a href="../Resources/de.lproj/Guide.md">Benutzerhandbuch</a> ·
  <a href="../README.md">Weitere Sprachen</a>
</p>

![Leafglide zeigt Beobachtungsnotizen mit Gliederung, Tabelle und Swift-Code](reading.png)

Leafglide ist eine native Lese-App für Markdown ab macOS 14. Du kannst lokale Dateien direkt schreibgeschützt öffnen, ohne Konto oder Import. Das gleiche Installationspaket funktioniert auf Macs mit Apple-Chip und auf Intel-Macs.

## Erste Schritte

1. Öffne die DMG-Datei und ziehe Leafglide in den Ordner „Programme“. Starte die App einmal von dort.
2. Drücke **⌘O** für eine oder mehrere Dateien und **⇧⌘O** für einen Ordner. Probiere die [Notizen aus dem Bildschirmfoto](山间观星笔记.md) aus.
3. Drücke **⌘,** und wähle **Allgemein → Sprache**, um die Sprache zu ändern. Die Anleitung findest du unter **Hilfe → Benutzerhandbuch**.
4. Unter **Leafglide → Standard-App und Übersicht…** kannst du die App für den Doppelklick und die Vorschau im Finder unabhängig voneinander einrichten.

## Lesen und suchen

- Springe über die Gliederung zu einem Abschnitt, suche mit **⌘F** und kehre mit **⌘[** zurück. Ohne geöffneten Ordner zeigt **Dateien** die offenen Dokumente des Fensters. Beim Schließen des letzten Dokuments beendet sich Leafglide.
- Wechsle mit **⌘/** zwischen Leseansicht und Quelltext. Lies Fußnoten, Formeln und Mermaid-Diagramme. Scrolle in breiten Tabellen seitwärts und kopiere einzelne Zellen oder ganze Tabellen.
- Öffne die Datei mit **⇧⌘E** in deinem Editor. Nach dem Sichern lädt Leafglide das Dokument neu und versucht, deine Leseposition beizubehalten. Den lokalen Verlauf kannst du in den Einstellungen löschen.

Die App unterstützt UTF-8-Dateien bis 32 MiB. Sehr viele Zeilen oder tiefe Verschachtelungen können die Verarbeitung begrenzen. Die Übersicht lädt große Dateien abschnittsweise und schätzt die Scrollposition. Formeln und Diagramme erscheinen als Quelltext. Die Darstellung von Tabellen und Codeblöcken kann an Abschnittsgrenzen abweichen.

## Aus dem Quellcode bauen

Du benötigst die vollständige Version von Xcode, Node.js, npm und Python 3. Beim ersten Build werden die Abhängigkeiten für [Swift](../Package.resolved) und [npm](../package-lock.json) geladen.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Das Skript erstellt eine lokal signierte App für deinen Mac. Verwende `LEAF_UNIVERSAL=1 Scripts/build.sh` für beide Architekturen. Prüfe das Paket mit `python3 -B Scripts/verify_bundle.py dist/Leafglide.app` und starte die Tests mit `Scripts/test.sh`.

## Hilfe und Lizenz

Gib bei einem [Fehlerbericht](https://github.com/haoqiangyu/Leafglide/issues) die macOS-Version, den Prozessor und die Schritte zum Nachstellen an. Entferne persönliche Daten aus Beispielen.

Für Leafglide gilt ausschließlich die [GNU GPL v3.0](../LICENSE). Siehe auch die [Lizenzhinweise](../COPYING.md) und die [Lizenzen der Komponenten und Schriften](../Resources/ThirdParty.json).
