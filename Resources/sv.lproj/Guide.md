# Användarhandbok för Leafglide

Tryck på **⌘O** och välj en eller flera Markdown- eller TXT-filer. Du kan också dra filer och mappar till fönstret. Byt språk med **⌘, → Allmänt → Språk**. Välj **Hjälp → Användarhandbok** för att öppna den här handboken igen.

## Sidofält och mappar

Klicka på en rubrik under **Disposition** för att gå till avsnittet. **⌥⌘J** markerar det aktuella avsnittet i dispositionen. Flytta med ↑ och ↓, fäll ihop med ← och fäll ut med →. Tryck på returtangenten eller mellanslag för att gå till rubriken. Esc återgår till texten utan att flytta läspositionen. Visa eller göm sidofältet med **⌃⌘S**.

**Filer** visar de öppna dokumenten i det här fönstret, även om du bara öppnat en fil. En bok markerar dokumentet du läser. Klicka på ett namn för att byta flik eller håll pekaren över namnet för att se sökvägen.

Öppna en mapp med **⇧⌘O** för att visa dess innehåll under Filer. Varje fönster visar en mapp. Om du släpper flera mappar öppnas den sista. Öppna sökfönstret med **⇧⌘F** för att söka i filnamn och text även i undermappar. Välj med ↑ och ↓ och öppna med returtangenten. Esc stänger sökfönstret. Listan visar högst 10 000 träffar. Ange hela filnamnet med ändelse för en mer exakt sökning. Välj **… → Stäng mapp** för att stänga mappträdet men behålla flikarna.

Mappar utan synliga Markdown-filer döljs i mappträdet. Klicka på en fil för att öppna den i en egen flik. Om filen redan är öppen växlar du till den fliken. En pil markerar dokument utanför mappen.

## Flikar och navigering

När du öppnar flera dokument samtidigt visas det sista först. De övriga läses in när du väljer deras flikar. Mappnamn på andra raden skiljer filer med samma namn åt.

| Åtgärd | Kortkommando |
| --- | --- |
| Sök bland öppna flikar | ⌘P |
| Sök bland senaste filer | ⌥⌘O |
| Föregående eller nästa flik | ⇧⌘[ eller ⇧⌘] |
| Föregående eller nästa rubrik | ⌥⌘[ eller ⌥⌘] |
| Gå bakåt eller framåt | ⌘[ eller ⌘] |
| Sök i flikens navigeringshistorik | ⌘Y |
| Stäng flik eller fönster | ⌘W eller ⇧⌘W |

Tryck på **⌘J** för att söka i dispositionen. Välj en rubrik med ↑ och ↓ och tryck på returtangenten. Tryck på **⌘L**, skriv radnumret och tryck på returtangenten för att gå till raden i källan.

Håll ned ⌘ när du klickar på en länk inom dokumentet eller till en lokal Markdown-fil för att öppna målet i en ny flik. Klicka på en fotnotssiffra för att läsa fotnoten och på siffran i början av noten för att återvända.

Med historiken påslagen kan du öppna upp till tio nyligen stängda dokument igen med **⇧⌘T** i samma fönster. Den tillfälliga listan rensas när du stänger fönstret eller rensar listan över senaste filer. Leafglide avslutas när du stänger det sista läsfönstret.

**⌘N** Nytt fönster · **⌘T** Ny flik · **⇧⌘O** Öppna mapp

**Läsinställningar → Allmänt → Öppna mapp**　Fråga varje gång / Aktuellt fönster / Nytt fönster

## Sökning och läsning

Sök med **⌘F** eller markera text och tryck på **⌘E**. Hoppa mellan träffar med **⌘G** och **⇧⌘G**. Knappen **Aa** skiljer på stora och små bokstäver. Bläddra med ↑ och ↓. Tryck på returtangenten för att återgå till texten eller Esc för att stänga sökningen.

När en mapp är öppen söker **⇧⌘F** i filnamnen och texten i Markdown-dokumenten i mappen och dess undermappar. Annars söker den i filnamn och text i alla öppna dokument i alla fönster.

Växla mellan läsvyn och Markdown-källan med **⌘/**. I läsvyn hittar du formler och Mermaid-diagram genom att söka efter ”Ekvation” eller ”diagram”. Bilder hittas via alternativtexten. Sök i källan för att hitta variabler, länkmål och Markdown-kod.

Tryck på **⌘,** och välj **Läsning** för att ändra typsnitt, radhöjd och utseende. Stäng av **Använd hela läsbredden** för att ange textbredden. Ändra storleken med **⌘+** och **⌘−** och återställ den med **⌘0**. Med VoiceOver-rotorn kan du bläddra bland rubriker, länkar, bilder och tabeller.

## Kopiera och redigera

Dubbelklicka för att markera ett ord och trippelklicka för ett stycke. **⌘A** följt av **⌘C** kopierar hela lästexten. Välj **Redigera → Kopiera ursprunglig Markdown** för att behålla formateringskoderna.

- Rulla breda tabeller i sidled med **⌥←** och **⌥→**. Högerklicka för att kopiera en cell eller rad. Under **Kopiera tabell** kan du välja Markdown eller TSV för Excel och Numbers.
- Klicka på en formel för att kopiera TeX. Högerklicka för att förstora den eller visa källan.
- Klicka på en bild eller ett diagram för att öppna det. Dubbelklicka för att zooma och dra för att panorera. **⌘9** anpassar bilden till fönstret och Esc stänger den.

Leafglide öppnar dokument med läsbehörighet. Välj en extern redigerare med **⇧⌘E**. Det påverkar inte förvalet i Finder. När du sparar försöker Leafglide hitta tillbaka till samma text. Om du har markerat text kan du kopiera den före uppdateringen. Avmarkera med Esc för att läsa den nya versionen. Granska de senaste ändringarna med **⌥⌘R**.

För att följa exempelvis en växande logg trycker du på **⌥⌘L**. Läsaren går till slutet och följer nytillkommen text. Rulla uppåt för att pausa och tryck på samma kortkommando för att fortsätta.

## Historik och åtkomst

Under **⌘, → Start och historik** kan du återställa fönster och flikar, visa startsidan eller sluta spara historik. Det sista alternativet kräver bekräftelse och rensar senaste filer, läspositioner, tidigare sessioner och nyligen stängda flikar. Originalfilerna bevaras. Välj **Rensa lista** på startsidan för att behålla läspositionerna.

Externa HTTPS-bilder läses inte in automatiskt som förval. Om du aktiverar dem får bildservrarna din nätverksadress. Ge bara tillgång till mappar som behövs för lokala bilder eller länkar. **Allmänt → Glöm mappbehörigheter** stänger alla mappträd men lämnar dokumenten öppna.

Välj ”Välj webbplatser…” för att tillåta bilder i dokumentet eller alltid lita på en HTTPS-webbplats. Hantera listan i de allmänna inställningarna. HTTP är okrypterat. Tillåt det manuellt bara i det här dokumentet.

Om en fil flyttas väljer du **Leta upp…** och anger den nya platsen. Om filen inte längre går att läsa kan du använda **Kopiera källa** för att rädda den senaste läsbara versionen innan du stänger fliken eller rensar cachen.

Välj **Spara som…** för att spara en kopia av den senaste läsbara versionen.

## Bokmärken och anteckningar

Lägg till eller ta bort ett bokmärke med **⌘D**. Markera text, skriv en anteckning med **⇧⌘N** och spara med **↩**. I Märken (**⌥⌘3**) kan du söka i en eller alla filer, dölja märken och exportera till Markdown. Sökvägar, utdrag och anteckningar finns kvar på datorn när du rensar historiken. Originalet förblir oförändrat. Om texten ändras kan du länka märken på nytt.

**⇧↩** · Ny rad

När du markerar text kan du använda verktygsfältet för att lägga till en anteckning, kopiera text eller lägga till eller ta bort ett bokmärke. Dölj verktygsfältet genom att stänga av **Visa verktygsfältet när text markeras** under **Läsinställningar**.

Klicka på text med prickad understrykning för att läsa anteckningen. Länkar öppnas som vanligt. Högerklicka och välj Visa anteckning. När en stor fil ändras söker läsaren efter flyttade avsnitt när du slutar rulla.

## Överblick i Finder

Tipset på startsidan visas bara om en annan app är förvald för `.md`-filer. Välj **Ställ in…** i tipset på startsidan för att öppna **Förvald app och Överblick**. Om du stänger tipset visas det igen efter en vecka. Stänger du det en gång till visas det inte mer. Du kan alltid öppna inställningarna från menyn **Leafglide**.

Välj **Leafglide → Förvald app och Överblick…** och sedan **Ange som förvald** för att öppna Markdown-filer i Leafglide. Under **Ange per filändelse** kan du välja en annan app för varje grupp av filändelser. Välj **Inställningar för Överblick…** och aktivera Leafglide under Överblick i Systeminställningar.

Markera en fil i Finder och tryck på mellanslag. Överblick använder systemets språk. Om du har flera tillägg för Markdown kan macOS välja ett annat. Stora filer läses in i delar och rullningsläget är ungefärligt. Formler och diagram visas som källkod. Appen läser in stora UTF-8-filer i delar efter behov. Komplexa dokument kan också nå en strukturgräns.
