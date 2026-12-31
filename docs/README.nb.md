# Leafglide

Les lokale Markdown-filer på Mac og forhåndsvis dem med mellomromstasten i Finder.

[Nettsted](https://leafglide.app/nb/) · [Last ned for macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Brukerveiledning](../Resources/nb.lproj/Guide.md) · [Andre språk](../README.md#languages)

## Installasjon

Leafglide er en Markdown-leser for macOS 14 og nyere. Åpne lokale filer med lesetilgang uten å opprette konto eller importere dokumentene. Den samme installasjonspakken fungerer på Mac med Apple-chip og Intel-prosessor.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Åpne DMG-filen, dra Leafglide til Programmer og start appen derfra én gang.

Velg **Leafglide → Standardapp og hurtigvisning…** for å angi hvilken app som åpner filene ved dobbeltklikk. Du kan slå på hurtigvisning i Finder uavhengig av dette valget. Utvidelsen følger systemspråket.

## Lesing og søk

| Handling | Snarvei |
| --- | --- |
| Åpne filer | `⌘O` |
| Bla i en mappe | `⇧⌘O` |
| Søk i filnavn og innhold i hele mappen | `⇧⌘F` |

![Observasjonsnotater i Leafglide med innholdsfortegnelse, tabell og Swift-kode](reading.png)

[notatene fra skjermbildet](山间观星笔记.md)

Bytt mellom tekst og kilde med `⌘/`. Les fotnoter, formler og Mermaid-diagrammer. Rull vannrett i brede tabeller og kopier celler eller hele tabellen.

Åpne filen i en ekstern editor med `⇧⌘E`. Når du lagrer, oppdaterer Leafglide teksten og prøver å beholde leseposisjonen. Den lokale leseloggen kan tømmes i innstillingene.

Trykk på `⌘,` og velg **Generelt → Språk** for å bytte språk. Veiledningen finner du under **Hjelp → Brukerveiledning**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** Appen laster inn store UTF-8-filer i deler etter behov. Svært mange linjer eller mange nivåer av innhold kan utløse en grense. Hurtigvisning gjengir formler og Mermaid-diagrammer når det er mulig, og laster store filer i deler. Rulleposisjonen er omtrentlig, og tabeller og kode kan se annerledes ut i overgangene.

## Homebrew · Oppdatering

- **Oppdatering** · `brew update` → `brew upgrade --cask leafglide`
- **Administrer en identisk kopi fra DMG-filen med Homebrew** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Bygg fra kildekoden

Du trenger fullversjonen av Xcode, Node.js, npm og Python 3. Første gang du bygger appen, lastes avhengighetene for [Swift](../Package.resolved) og [npm](../package-lock.json) ned fra nettet.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Tilbakemeldinger og lisens

Når du [melder fra om en feil](https://github.com/haoqiangyu/Leafglide/issues), oppgi macOS-versjon, prosessortype og trinn for å gjenskape feilen. Legg gjerne ved et lite Markdown-eksempel uten personlige filstier og fortrolige opplysninger.

Leafglide distribueres under [GNU GPL, kun versjon 3](../LICENSE). Se [informasjon om kildekode og lisens](../COPYING.md). [Komponenter og fonter fra tredjeparter](../Resources/ThirdParty.json) beholder sine egne lisenser.
