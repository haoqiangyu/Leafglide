# Leafglide

Läs lokala Markdown-filer på Mac. Tryck på mellanslag i Finder för en förhandsvisning.

[Webbplats](https://leafglide.app/sv/) · [Hämta för macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Användarhandbok](../Resources/sv.lproj/Guide.md) · [Andra språk](../README.md#languages)

## Installation

Leafglide är en Markdown-läsare för macOS 14 eller senare. Dokumenten öppnas med läsbehörighet. Samma installationsfil för Mac med Apple-chip och Intel-processor innehåller både läsaren och tillägget för Överblick i Finder.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Öppna DMG-filen, dra Leafglide till Program och starta appen därifrån en gång.

Under **Leafglide → Förvald app och Överblick…** kan du välja vilken app som öppnar Markdown-filer eller gå till Systeminställningar för att aktivera Överblick. Inställningarna är oberoende av varandra.

## Läsning och navigering

| Åtgärd | Kortkommando |
| --- | --- |
| Öppna filer | `⌘O` |
| Bläddra i en mapp | `⇧⌘O` |
| Sök i filnamn och innehåll i hela mappen | `⇧⌘F` |

![Leafglide visar anteckningar om stjärnskådning med disposition, tabell och Swift-kod](reading.png)

[anteckningarna på kinesiska från skärmbilden](山间观星笔记.md)

Växla mellan läsvyn och Markdown-källan med `⌘/`. Läs färgmarkerad kod, fotnoter, formler och Mermaid-diagram. Rulla breda tabeller i sidled och kopiera enskilda celler eller hela tabellen.

Öppna en extern redigerare med `⇧⌘E`. När du sparar läser Leafglide in dokumentet igen och försöker återgå till samma text.

Tryck på `⌘,` och välj **Allmänt → Språk**. Öppna **Hjälp → Användarhandbok** för att läsa handboken på valt språk.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** Appen läser in stora UTF-8-filer i delar efter behov. Det finns även gränser för radantal och nästlingsdjup. Överblick läser in stora filer efter behov och uppskattar rullningsläget. Tabeller och kod kan se annorlunda ut vid gränsen mellan två delar. Formler och Mermaid-diagram återges när det är möjligt.

## Homebrew · Uppdatera

- **Uppdatera** · `brew update` → `brew upgrade --cask leafglide`
- **Hantera en identisk kopia från DMG-filen med Homebrew** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Bygg från källkod

Installera hela Xcode, Node.js, npm och Python 3. Första gången hämtas beroendena för [Swift](../Package.resolved) och [npm](../package-lock.json) via internet.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Synpunkter och licens

Ange macOS-version, processortyp och hur problemet kan återskapas när du [rapporterar ett fel](https://github.com/haoqiangyu/Leafglide/issues). Ta bort personliga sökvägar, inloggningsuppgifter och privat innehåll från exemplen.

Leafglide distribueras under [GNU GPL v3.0 only](../LICENSE). Se [information om källkod och licens](../COPYING.md) och [licenser för tredjepartskomponenter](../Resources/ThirdParty.json).
