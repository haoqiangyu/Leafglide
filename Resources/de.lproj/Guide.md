# Leafglide – Benutzerhandbuch

Drücke **⌘O**, um eine oder mehrere Dateien zu öffnen. Du kannst auch Markdown- und TXT-Dateien oder Ordner auf das Fenster ziehen. Leafglide öffnet die Originale schreibgeschützt.

## Im Dokument navigieren

In der Seitenleiste zeigt **Gliederung** die Überschriften des Dokuments. Wenn du einen Abschnitt zuklappst, bleibt seine Überschrift beim Lesen der Unterabschnitte hervorgehoben. **Dateien** zeigt die offenen Dokumente des Fensters, auch wenn du nur eine Datei geöffnet hast. Sobald du einen Ordner öffnest, siehst du dort dessen Inhalt.

- **⌥⌘J** markiert den aktuellen Abschnitt in der Gliederung. Mit ↑ und ↓ wechselst du die Überschrift. Mit ← klappst du einen Abschnitt zu oder gehst eine Ebene höher, mit → klappst du ihn auf oder gehst eine Ebene tiefer. Drücke die Eingabe- oder Leertaste zum Springen. Esc bringt dich ohne Sprung zurück zum Text.
- **⌘J** öffnet die Suche in der Gliederung. Drücke **⌘L**, gib eine Zeilennummer ein und drücke die Eingabetaste, um zur Quelltextzeile zu springen.
- **⌘[** führt zur vorherigen Position, **⌘]** wieder vorwärts. Mit **⌘Y** durchsuchst du den Navigationsverlauf des Tabs nach Datei, Überschrift oder Text.

Halte beim Klicken auf einen internen Link oder einen Link zu einer lokalen Markdown-Datei ⌘ gedrückt. Das Ziel öffnet sich im benachbarten Tab. Mit **⌘W** schließt du ihn und kehrst zur vorherigen Textstelle zurück. Weblinks öffnen sich im Browser. Klicke auf eine Fußnotenziffer für die Anmerkung und dort auf die Ziffer, um zur Textstelle zurückzukehren.

## Ordner und Tabs

Öffne mit **⇧⌘O** einen Ordner. **⇧⌘F** öffnet die Suche nach Dateinamen und Text, auch in Unterordnern. Genaue Treffer stehen oben. Wähle mit ↑ und ↓ und öffne mit der Eingabetaste. Esc schließt das Suchfenster. Die Liste zeigt bis zu 10.000 Einträge. Falls Änderungen fehlen, aktualisiere den Ordner über die Taste neben dem Ordnernamen. **… → Ordner schließen** lässt die Tabs geöffnet.

Ordner ohne sichtbare Markdown-Dateien bleiben im Ordnerbaum ausgeblendet. Klicke auf eine Datei, um sie in einem eigenen Tab zu öffnen. Ist sie bereits geöffnet, wechselst du zu diesem Tab. Ein Pfeil kennzeichnet Dokumente außerhalb des Ordners.

Wenn du mehrere Dateien gleichzeitig öffnest, wird die letzte zuerst angezeigt. Die anderen werden beim Wechsel zum jeweiligen Tab geladen. Pro Fenster öffnet sich nur der letzte abgelegte Ordner.

| Aktion | Tastenkürzel |
| --- | --- |
| Tabs nach Name oder Pfad suchen | ⌘P |
| Vorheriger oder nächster Tab | ⇧⌘[ oder ⇧⌘] |
| Zuletzt verwendete Dateien suchen | ⌥⌘O |
| Geschlossenen Tab erneut öffnen | ⇧⌘T |
| Tab oder Fenster schließen | ⌘W oder ⇧⌘W |

Beim Schließen des letzten Lesefensters beendet sich Leafglide. Solange das Fenster geöffnet und der Verlauf aktiviert ist, kannst du bis zu zehn geschlossene Tabs wiederherstellen. Beim Leeren der Liste der letzten Dateien wird auch diese temporäre Liste gelöscht.

**⌘N** Neues Fenster · **⌘T** Neuer Tab · **⇧⌘O** Ordner öffnen

**Leseeinstellungen → Allgemein → Ordner öffnen**　Immer fragen / Aktuelles Fenster / Neues Fenster

## Lesen und suchen

Drücke **⌘F** zum Suchen oder **⌘E**, um nach dem ausgewählten Text zu suchen. Mit **Aa** beachtest du die Groß- und Kleinschreibung. Wechsle mit **⌘G** und **⇧⌘G** zwischen Treffern. Blättere mit ↑ und ↓, kehre mit der Eingabetaste zum Text zurück und schließe die Suche mit Esc.

Bei geöffnetem Ordner durchsucht **⇧⌘F** die Dateinamen und den Text der Markdown-Dokumente im Ordner und in allen Unterordnern. Sonst durchsucht der Befehl die Dateinamen und den Text aller geöffneten Dokumente in allen Fenstern.

Suche in der Leseansicht nach „Gleichung“ oder „Diagramm“, um eingebettete Inhalte zu finden. Auch Alternativtexte von Bildern werden durchsucht. Wechsle für URLs, Variablen und Markdown-Zeichen mit **⌘/** zum Quelltext. Die Trefferzahl kann sich je nach Ansicht unterscheiden.

Unter **⌘, → Lesen** stellst du Schrift, Zeilenhöhe, Textbreite und Erscheinungsbild ein. Mit **⌘+** und **⌘−** änderst du die Größe, mit **⌘0** setzt du sie zurück. Mit dem VoiceOver-Rotor navigierst du zwischen Überschriften, Links, Bildern und Tabellen. **Gesamtes Dokument** erlaubt auch die Auswahl von Text außerhalb des sichtbaren Bereichs.

## Kopieren und bearbeiten

Doppelklicke auf ein Wort oder klicke dreimal, um einen Absatz auszuwählen. **⌘A** und **⌘C** kopieren den Lesetext. Für die Markdown-Zeichen wähle **Bearbeiten → Original-Markdown kopieren**.

- Scrolle in breiten Tabellen horizontal oder drücke **⌥←** und **⌥→**. Über das Kontextmenü kopierst du Zellen oder Zeilen. **Tabelle kopieren** bietet Markdown und TSV für Excel oder Numbers.
- Klicke auf eine Formel, um ihren TeX-Code zu kopieren. Mit einem Rechtsklick kannst du sie vergrößern oder den Quelltext ansehen. Klicke auf ein Diagramm zum Vergrößern. Falls die Darstellung fehlschlägt, kannst du den Mermaid-Quelltext prüfen.
- Klicke auf ein Bild zum Öffnen, doppelklicke zum Zoomen und ziehe das Bild zum Verschieben. **⌘9** passt es ans Fenster an. Esc schließt die Vorschau.

Mit **⇧⌘E** wählst du einen externen Editor. Du kannst dir die Wahl merken lassen oder sie unter **Leseeinstellungen → Allgemein** ändern. Nach dem Sichern versucht Leafglide, die Leseposition zu halten. Markierten Text kannst du vor dem Aktualisieren kopieren. Drücke Esc zum Aufheben der Auswahl oder wähle **Jetzt aktualisieren**. **⌥⌘R** zeigt die letzten Änderungen und führt zum betroffenen Quelltext.

Für fortlaufend ergänzte Dateien drücke **⌥⌘L**. Leafglide springt ans Ende und folgt neuen Inhalten. Scrollen nach oben oder ein Sprung zu einem Abschnitt pausiert die Verfolgung. Drücke das Tastenkürzel erneut, um sie fortzusetzen.

## Sprache, Verlauf und Zugriff

Öffne diese Anleitung über **Hilfe → Benutzerhandbuch**. Mit **⌘, → Allgemein → Sprache** legst du die Sprache fest oder übernimmst die Systemsprache.

Unter **Start und Verlauf** kannst du Fenster und Tabs wiederherstellen, die Startseite mit gespeicherten Lesepositionen anzeigen oder den Verlauf deaktivieren. Die letzte Option löscht nach Bestätigung die Liste der letzten Dateien, Lesepositionen, Sitzungen und geschlossenen Tabs. Die Originaldateien bleiben erhalten. **Liste leeren** auf der Startseite behält die Lesepositionen bei.

Externe HTTPS-Bilder werden standardmäßig nicht geladen. Beim Laden erhält der Bildserver deine Netzwerkadresse. Erlaube bei lokalen Links und Bildern nur den Zugriff auf den benötigten Ordner. **Allgemein → Ordnerzugriffe widerrufen** schließt die Ordnerbäume und lässt die Dokumente geöffnet.

Unter „Websites wählen…“ kannst du Bilder nur für dieses Dokument erlauben oder einer HTTPS-Website dauerhaft vertrauen. Die Liste verwaltest du in den allgemeinen Einstellungen. HTTP ist unverschlüsselt. Nur für dieses Dokument manuell erlauben.

Wähle nach dem Verschieben einer Datei **Datei suchen…** und gib den neuen Speicherort an. Siehst du noch die letzte lesbare Version, kannst du sie mit **Quelltext kopieren** sichern, solange sie im Speicher ist. Die App lädt große UTF-8-Dateien bei Bedarf abschnittsweise. Teile sehr komplexe Dokumente bei Bedarf in kleinere Dateien auf.

Mit **Sichern unter…** sicherst du eine Kopie der letzten lesbaren Version.

## Lesezeichen und Notizen

Mit **⌘D** setzt oder entfernst du ein Lesezeichen. Wähle Text aus, schreibe mit **⇧⌘N** eine Notiz und sichere sie mit **↩**. Mit **⌥⌘3** öffnest du „Marken“. Dort kannst du in einer oder allen Dateien suchen, Marken ausblenden und als Markdown exportieren. Dateipfade, Auszüge und Notizen bleiben auch nach dem Löschen des Verlaufs auf deinem Mac. Die Originale bleiben unverändert. Geänderte Textstellen kannst du unter „Ohne Bezug“ neu zuordnen.

**⇧↩** · Neue Zeile

Wenn du Text auswählst, kannst du in der Werkzeugleiste eine Notiz hinzufügen, Text kopieren oder ein Lesezeichen setzen oder entfernen. Um die Leiste auszublenden, deaktiviere **Werkzeugleiste bei Textauswahl anzeigen** unter **Leseeinstellungen**.

Klicke auf gepunktet unterstrichenen Text, um die Notiz zu lesen. Links lassen sich wie gewohnt öffnen. Wähle per Rechtsklick „Notiz anzeigen“. Nach Änderungen an großen Dateien wird in Scrollpausen nach verschobenen Passagen gesucht.

## Vorschau im Finder

Wähle unter **Leafglide → Standard-App und Übersicht…** die Option **Als Standard festlegen**, um Markdown-Dateien mit Leafglide zu öffnen. Unter **Nach Dateiendung festlegen** kannst du für jede Gruppe von Dateiendungen eine andere App auswählen.

Der Hinweis auf der Startseite erscheint nur, wenn eine andere App als Standard für `.md`-Dateien festgelegt ist. Mit **Einrichten…** im Hinweis auf der Startseite öffnest du die Einstellungen für Standard-App und Übersicht. Wenn du den Hinweis schließt, erscheint er nach einer Woche erneut. Schließt du ihn ein zweites Mal, bleibt er ausgeblendet. Die Einstellungen erreichst du weiterhin über das Menü **Leafglide**.

Klicke auf **Übersicht einrichten…** und aktiviere Leafglide unter „Übersicht“. Wähle im Finder eine Datei und drücke die Leertaste. Die Vorschau nutzt die Systemsprache und funktioniert unabhängig von der Standard-App. Bei mehreren passenden Erweiterungen kann macOS eine andere wählen.

Die Vorschau zeigt Formeln und Diagramme als Quelltext und bis zu fünf lokale Miniaturbilder. Große Dateien werden abschnittsweise geladen. Die Scrollposition ist geschätzt und manche Tabellen oder Codeblöcke können anders aussehen. Öffne die Datei in Leafglide für das vollständige Layout.
