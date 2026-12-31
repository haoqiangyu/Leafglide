# Leafglide

Læs lokale Markdown-arkiver på din Mac, og se en forhåndsvisning med mellemrumstasten i Finder.

[Websted](https://leafglide.app/da/) · [Hent til macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Brugervejledning](../Resources/da.lproj/Guide.md) · [Andre sprog](../README.md#languages)

## Installation

Leafglide er en Markdown-læser til macOS 14 og nyere. Åbn lokale arkiver med læseadgang uden at oprette en konto eller importere dokumenterne. Samme installationspakke fungerer på Mac med Apple-chip og Intel-processor.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Åbn DMG-arkivet, træk Leafglide til Programmer, og start appen derfra én gang.

Vælg **Leafglide → Standardapp og Vis…** for at angive, hvilken app der åbner arkiver ved dobbeltklik. Du kan slå forhåndsvisning i Finder til uafhængigt af dette valg. Udvidelsen følger systemsproget.

## Læsning og søgning

| Handling | Genvej |
| --- | --- |
| Åbn arkiver | `⌘O` |
| Gennemse en mappe | `⇧⌘O` |
| Søg i arkivnavne og indhold i hele mappen | `⇧⌘F` |

![Observationsnoter i Leafglide med indholdsfortegnelse, tabel og Swift-kode](reading.png)

[noterne fra skærmbilledet](山间观星笔记.md)

Skift mellem tekst og kilde med `⌘/`. Læs fodnoter, formler og Mermaid-diagrammer. Rul vandret i brede tabeller, og kopiér celler eller hele tabellen.

Åbn arkivet i et eksternt redigeringsprogram med `⇧⌘E`. Når du gemmer, opdaterer Leafglide teksten og forsøger at bevare din læseposition. Du kan rydde den lokale læsehistorik i indstillingerne.

Tryk på `⌘,`, og vælg **Generelt → Sprog** for at skifte sprog. Du finder vejledningen under **Hjælp → Brugervejledning**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** Appen indlæser store UTF-8-arkiver i dele efter behov. Dokumenter med mange linjer eller dybt indlejret indhold kan overskride grænserne. Forhåndsvisningen gengiver formler og Mermaid-diagrammer, når det er muligt, og indlæser store arkiver i dele. Rullepositionen er omtrentlig, og tabeller og kode kan se anderledes ud ved overgangene.

## Homebrew · Opdatering

- **Opdatering** · `brew update` → `brew upgrade --cask leafglide`
- **Administrer en identisk kopi fra DMG-arkivet med Homebrew** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Byg fra kildekoden

Du skal bruge den fulde version af Xcode, Node.js, npm og Python 3. Første gang du bygger appen, hentes afhængighederne til [Swift](../Package.resolved) og [npm](../package-lock.json) fra nettet.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Feedback og licens

Når du [rapporterer en fejl](https://github.com/haoqiangyu/Leafglide/issues), så oplys macOS-version, processortype og trin til at genskabe fejlen. Vedlæg gerne et lille Markdown-eksempel uden personlige arkivstier og fortrolige oplysninger.

Leafglide distribueres under [GNU GPL, kun version 3](../LICENSE). Se [oplysninger om kildekode og licens](../COPYING.md). [Komponenter og skrifter fra tredjeparter](../Resources/ThirdParty.json) beholder deres egne licenser.
