<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Læs lokale Markdown-arkiver på din Mac, og se en forhåndsvisning med mellemrumstasten i Finder.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Hent til macOS</strong></a> ·
  <a href="../Resources/da.lproj/Guide.md">Brugervejledning</a> ·
  <a href="../README.md">Andre sprog</a>
</p>

![Observationsnoter i Leafglide med indholdsfortegnelse, tabel og Swift-kode](reading.png)

Leafglide er en Markdown-læser til macOS 14 og nyere. Åbn lokale arkiver med læseadgang uden at oprette en konto eller importere dokumenterne. Samme installationspakke fungerer på Mac med Apple-chip og Intel-processor.

## Kom i gang

1. Åbn DMG-arkivet, træk Leafglide til Programmer, og start appen derfra én gang.
2. Åbn arkiver med **⌘O** eller en mappe med **⇧⌘O**. Prøv eventuelt [noterne fra skærmbilledet](山间观星笔记.md).
3. Tryk på **⌘,**, og vælg **Generelt → Sprog** for at skifte sprog. Du finder vejledningen under **Hjælp → Brugervejledning**.
4. Vælg **Leafglide → Standardapp og Vis…** for at angive, hvilken app der åbner arkiver ved dobbeltklik. Du kan slå forhåndsvisning i Finder til uafhængigt af dette valg. Udvidelsen følger systemsproget.

## Læsning og søgning

- Vælg en overskrift i indholdsfortegnelsen, søg med **⌘F**, og gå tilbage med **⌘[**. Når du ikke har åbnet en mappe, viser **Arkiver** dokumenterne i vinduet. Leafglide slutter, når du lukker det sidste dokument.
- Skift mellem tekst og kilde med **⌘/**. Læs fodnoter, formler og Mermaid-diagrammer. Rul vandret i brede tabeller, og kopiér celler eller hele tabellen.
- Åbn arkivet i et eksternt redigeringsprogram med **⇧⌘E**. Når du gemmer, opdaterer Leafglide teksten og forsøger at bevare din læseposition. Du kan rydde den lokale læsehistorik i indstillingerne.

Appen understøtter UTF-8-arkiver på op til 32 MiB. Dokumenter med mange linjer eller dybt indlejret indhold kan overskride grænserne. Forhåndsvisningen viser kilden til formler og diagrammer og indlæser store arkiver i dele. Rullepositionen er omtrentlig, og tabeller og kode kan se anderledes ud ved overgangene.

## Byg fra kildekoden

Du skal bruge den fulde version af Xcode, Node.js, npm og Python 3. Første gang du bygger appen, hentes afhængighederne til [Swift](../Package.resolved) og [npm](../package-lock.json) fra nettet.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Scriptet opretter en lokalt signeret app til din Mac. Byg til begge arkitekturer med `LEAF_UNIVERSAL=1 Scripts/build.sh`. Kontrollér appen med `python3 -B Scripts/verify_bundle.py dist/Leafglide.app`, og kør testene med `Scripts/test.sh`.

## Feedback og licens

Når du [rapporterer en fejl](https://github.com/haoqiangyu/Leafglide/issues), så oplys macOS-version, processortype og trin til at genskabe fejlen. Vedlæg gerne et lille Markdown-eksempel uden personlige arkivstier og fortrolige oplysninger.

Leafglide distribueres under [GNU GPL, kun version 3](../LICENSE). Se [oplysninger om kildekode og licens](../COPYING.md). [Komponenter og skrifter fra tredjeparter](../Resources/ThirdParty.json) beholder deres egne licenser.
