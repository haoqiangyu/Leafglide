<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Läs lokala Markdown-filer på Mac. Tryck på mellanslag i Finder för en förhandsvisning.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Hämta för macOS</strong></a> ·
  <a href="../Resources/sv.lproj/Guide.md">Användarhandbok</a> ·
  <a href="../README.md">Andra språk</a>
</p>

![Leafglide visar anteckningar om stjärnskådning med disposition, tabell och Swift-kod](reading.png)

Leafglide är en Markdown-läsare för macOS 14 eller senare. Dokumenten öppnas med läsbehörighet. Samma installationsfil för Mac med Apple-chip och Intel-processor innehåller både läsaren och tillägget för Överblick i Finder.

## Kom igång

1. Öppna DMG-filen, dra Leafglide till Program och starta appen därifrån en gång.
2. Öppna filer med **⌘O** eller en mapp med **⇧⌘O**. Prova gärna [anteckningarna på kinesiska från skärmbilden](山间观星笔记.md).
3. Tryck på **⌘,** och välj **Allmänt → Språk**. Öppna **Hjälp → Användarhandbok** för att läsa handboken på valt språk.
4. Under **Leafglide → Förvald app och Överblick…** kan du välja vilken app som öppnar Markdown-filer eller gå till Systeminställningar för att aktivera Överblick. Inställningarna är oberoende av varandra.

## Läsning och navigering

- När ingen mapp är öppen visar **Filer** dokumenten i det aktuella fönstret. Leafglide avslutas när du stänger det sista dokumentet.
- Gå till en rubrik via dispositionen, sök med **⌘F** och gå tillbaka med **⌘[**. Varje flik minns sin läsposition.
- Växla mellan läsvyn och Markdown-källan med **⌘/**. Läs färgmarkerad kod, fotnoter, formler och Mermaid-diagram. Rulla breda tabeller i sidled och kopiera enskilda celler eller hela tabellen.
- Öppna en extern redigerare med **⇧⌘E**. När du sparar läser Leafglide in dokumentet igen och försöker återgå till samma text.
- Du behöver varken konto eller import. Rensa senaste filer och läspositioner i inställningarna.

Läsaren stöder UTF-8-filer på upp till 32 MiB. Det finns även gränser för radantal och nästlingsdjup. Överblick läser in stora filer efter behov och uppskattar rullningsläget. Tabeller och kod kan se annorlunda ut vid gränsen mellan två delar. Formler och diagram visas som källkod.

## Bygg från källkod

Installera hela Xcode, Node.js, npm och Python 3. Första gången hämtas beroendena för [Swift](../Package.resolved) och [npm](../package-lock.json) via internet.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Som standard signeras appen lokalt för din Mac. Använd följande kommandon för att bygga för båda arkitekturerna, verifiera appen och köra testerna.

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

## Synpunkter och licens

Ange macOS-version, processortyp och hur problemet kan återskapas när du [rapporterar ett fel](https://github.com/haoqiangyu/Leafglide/issues). Ta bort personliga sökvägar, inloggningsuppgifter och privat innehåll från exemplen.

Leafglide distribueras under [GNU GPL v3.0 only](../LICENSE). Se [information om källkod och licens](../COPYING.md) och [licenser för tredjepartskomponenter](../Resources/ThirdParty.json).
