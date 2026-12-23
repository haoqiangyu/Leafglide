<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Les lokale Markdown-filer på Mac og forhåndsvis dem med mellomromstasten i Finder.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Last ned for macOS</strong></a> ·
  <a href="../Resources/nb.lproj/Guide.md">Brukerveiledning</a> ·
  <a href="../README.md">Andre språk</a>
</p>

![Observasjonsnotater i Leafglide med innholdsfortegnelse, tabell og Swift-kode](reading.png)

Leafglide er en Markdown-leser for macOS 14 og nyere. Åpne lokale filer med lesetilgang uten å opprette konto eller importere dokumentene. Den samme installasjonspakken fungerer på Mac med Apple-chip og Intel-prosessor.

## Kom i gang

1. Åpne DMG-filen, dra Leafglide til Programmer og start appen derfra én gang.
2. Åpne filer med **⌘O** eller en mappe med **⇧⌘O**. Prøv gjerne [notatene fra skjermbildet](山间观星笔记.md).
3. Trykk på **⌘,** og velg **Generelt → Språk** for å bytte språk. Veiledningen finner du under **Hjelp → Brukerveiledning**.
4. Velg **Leafglide → Standardapp og hurtigvisning…** for å angi hvilken app som åpner filene ved dobbeltklikk. Du kan slå på hurtigvisning i Finder uavhengig av dette valget. Utvidelsen følger systemspråket.

## Lesing og søk

- Velg en overskrift i innholdsfortegnelsen, søk med **⌘F** og gå tilbake med **⌘[**. Når ingen mappe er åpen, viser **Filer** dokumentene i vinduet. Leafglide avsluttes når du lukker det siste dokumentet.
- Bytt mellom tekst og kilde med **⌘/**. Les fotnoter, formler og Mermaid-diagrammer. Rull vannrett i brede tabeller og kopier celler eller hele tabellen.
- Åpne filen i en ekstern editor med **⇧⌘E**. Når du lagrer, oppdaterer Leafglide teksten og prøver å beholde leseposisjonen. Den lokale leseloggen kan tømmes i innstillingene.

Appen støtter UTF-8-filer på opptil 32 MiB. Svært mange linjer eller mange nivåer av innhold kan utløse en grense. Hurtigvisning viser kilden til formler og diagrammer og laster store filer i deler. Rulleposisjonen er omtrentlig, og tabeller og kode kan se annerledes ut i overgangene.

## Bygg fra kildekoden

Du trenger fullversjonen av Xcode, Node.js, npm og Python 3. Første gang du bygger appen, lastes avhengighetene for [Swift](../Package.resolved) og [npm](../package-lock.json) ned fra nettet.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Skriptet lager en lokalt signert app for Macen din. Bygg for begge arkitekturer med `LEAF_UNIVERSAL=1 Scripts/build.sh`. Kontroller appen med `python3 -B Scripts/verify_bundle.py dist/Leafglide.app` og kjør testene med `Scripts/test.sh`.

## Tilbakemeldinger og lisens

Når du [melder fra om en feil](https://github.com/haoqiangyu/Leafglide/issues), oppgi macOS-versjon, prosessortype og trinn for å gjenskape feilen. Legg gjerne ved et lite Markdown-eksempel uten personlige filstier og fortrolige opplysninger.

Leafglide distribueres under [GNU GPL, kun versjon 3](../LICENSE). Se [informasjon om kildekode og lisens](../COPYING.md). [Komponenter og fonter fra tredjeparter](../Resources/ThirdParty.json) beholder sine egne lisenser.
