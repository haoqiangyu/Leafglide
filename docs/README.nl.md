<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Lees Markdown op je Mac en druk in Finder op de spatiebalk voor een voorvertoning.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Download voor macOS</strong></a> ·
  <a href="../Resources/nl.lproj/Guide.md">Gebruikershandleiding</a> ·
  <a href="../README.md">Andere talen</a>
</p>

![Sterrenkundige notities in Leafglide met documentoverzicht, tabel en Swift-code](reading.png)

Leafglide is een Markdown-lezer voor macOS 14 en nieuwer. Je opent lokale bestanden met alleen leestoegang, zonder account of import. Hetzelfde installatiepakket werkt op Macs met een Apple chip en op Intel-Macs.

## Aan de slag

1. Open het DMG-bestand, sleep Leafglide naar de map ‘Apps’ en start de app daar één keer.
2. Druk op **⌘O** om bestanden te openen of op **⇧⌘O** om door een map te bladeren. Probeer de [notities op de schermafbeelding](山间观星笔记.md).
3. Druk op **⌘,** en kies **Algemeen → Taal** om de taal te wijzigen. Je vindt de handleiding via **Help → Gebruikershandleiding**.
4. Onder **Leafglide → Standaardapp en Snelle weergave…** stel je de app voor dubbelklikken en de Finder-extensie voor voorvertoningen apart in.

## Lezen en zoeken

- Ga via het overzicht naar een sectie, zoek met **⌘F** en ga terug met **⌘[**. Als er geen map open is, toont **Bestanden** de open documenten van het venster. Leafglide stopt zodra je het laatste document sluit.
- Schakel met **⌘/** tussen de opgemaakte tekst en de bron. Bekijk voetnoten, formules en Mermaid-diagrammen. Scrol horizontaal door brede tabellen en kopieer losse cellen of een hele tabel.
- Open het bestand met **⇧⌘E** in je editor. Zodra je het bewaart, laadt Leafglide het document opnieuw en probeert het je leespositie te behouden. Je kunt de lokale geschiedenis wissen in de instellingen.

De app leest UTF-8-bestanden tot 32 MiB. Documenten met zeer veel regels of diepe nesting kunnen de verwerkingslimieten overschrijden. Snelle weergave laadt grote bestanden in delen, schat de scrolpositie en toont de bron van formules en diagrammen. De opmaak van tabellen en codeblokken kan op de grens tussen delen afwijken.

## Bouwen vanuit de broncode

Installeer de volledige versie van Xcode, Node.js, npm en Python 3. De eerste build downloadt de afhankelijkheden voor [Swift](../Package.resolved) en [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Het script maakt een lokaal ondertekende app voor je Mac. Gebruik `LEAF_UNIVERSAL=1 Scripts/build.sh` voor beide architecturen. Controleer het pakket met `python3 -B Scripts/verify_bundle.py dist/Leafglide.app` en voer de tests uit met `Scripts/test.sh`.

## Hulp en licentie

Vermeld bij een [probleemmelding](https://github.com/haoqiangyu/Leafglide/issues) de macOS-versie, de processor en de stappen om het probleem te reproduceren. Verwijder privégegevens uit voorbeelden.

Leafglide valt uitsluitend onder de [GNU GPL v3.0](../LICENSE). Bekijk de [licentievoorwaarden](../COPYING.md) en de [licenties van onderdelen en lettertypen](../Resources/ThirdParty.json).
