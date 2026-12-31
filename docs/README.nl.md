# Leafglide

Lees Markdown op je Mac en druk in Finder op de spatiebalk voor een voorvertoning.

[Website](https://leafglide.app/nl/) · [Download voor macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Gebruikershandleiding](../Resources/nl.lproj/Guide.md) · [Andere talen](../README.md#languages)

## Installatie

Leafglide is een Markdown-lezer voor macOS 14 en nieuwer. Je opent lokale bestanden met alleen leestoegang, zonder account of import. Hetzelfde installatiepakket werkt op Macs met een Apple chip en op Intel-Macs.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Open het DMG-bestand, sleep Leafglide naar de map ‘Apps’ en start de app daar één keer.

Onder **Leafglide → Standaardapp en Snelle weergave…** stel je de app voor dubbelklikken en de Finder-extensie voor voorvertoningen apart in.

## Lezen en zoeken

| Actie | Sneltoets |
| --- | --- |
| Bestanden openen | `⌘O` |
| Een map openen | `⇧⌘O` |
| Bestandsnamen en inhoud in een map doorzoeken | `⇧⌘F` |

![Sterrenkundige notities in Leafglide met documentoverzicht, tabel en Swift-code](reading.png)

[notities op de schermafbeelding](山间观星笔记.md)

Schakel met `⌘/` tussen de opgemaakte tekst en de bron. Bekijk voetnoten, formules en Mermaid-diagrammen. Scrol horizontaal door brede tabellen en kopieer losse cellen of een hele tabel.

Open het bestand met `⇧⌘E` in je editor. Zodra je het bewaart, laadt Leafglide het document opnieuw en probeert het je leespositie te behouden. Je kunt de lokale geschiedenis wissen in de instellingen.

Druk op `⌘,` en kies **Algemeen → Taal** om de taal te wijzigen. Je vindt de handleiding via **Help → Gebruikershandleiding**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** De app laadt grote UTF-8-bestanden zo nodig in delen. Documenten met zeer veel regels of diepe nesting kunnen de verwerkingslimieten overschrijden. Snelle weergave laadt grote bestanden in delen, schat de scrolpositie en geeft waar mogelijk formules en Mermaid-diagrammen opgemaakt weer. De opmaak van tabellen en codeblokken kan op de grens tussen delen afwijken.

## Homebrew · Bijwerken

- **Bijwerken** · `brew update` → `brew upgrade --cask leafglide`
- **Een identieke installatie uit de DMG met Homebrew beheren** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Bouwen vanuit de broncode

Installeer de volledige versie van Xcode, Node.js, npm en Python 3. De eerste build downloadt de afhankelijkheden voor [Swift](../Package.resolved) en [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Hulp en licentie

Vermeld bij een [probleemmelding](https://github.com/haoqiangyu/Leafglide/issues) de macOS-versie, de processor en de stappen om het probleem te reproduceren. Verwijder privégegevens uit voorbeelden.

Leafglide valt uitsluitend onder de [GNU GPL v3.0](../LICENSE). Bekijk de [licentievoorwaarden](../COPYING.md) en de [licenties van onderdelen en lettertypen](../Resources/ThirdParty.json).
