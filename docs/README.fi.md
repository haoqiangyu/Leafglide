# Leafglide

Lue paikallisia Markdown-tiedostoja Macilla. Esikatsele painamalla välilyöntiä Finderissa.

[Verkkosivusto](https://leafglide.app/fi/) · [Lataa macOS:lle](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Käyttöopas](../Resources/fi.lproj/Guide.md) · [Muut kielet](../README.md#languages)

## Asennus

Leafglide on Markdown-lukija macOS 14:lle ja sitä uudemmille versioille. Dokumentit avataan vain lukua varten. Applen sirulla ja Intel-prosessorilla varustetuissa Maceissa toimii sama asennuspaketti, joka sisältää sekä lukijan että Finderin Pikakatselu-laajennuksen.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Avaa DMG-tiedosto, vedä Leafglide Apit-kansioon ja käynnistä se sieltä kerran.

Kohdasta **Leafglide → Oletusappi ja Pikakatselu…** voit valita Markdown-tiedostot avaavan apin tai siirtyä Järjestelmäasetuksiin ottamaan Pikakatselun käyttöön. Asetukset ovat toisistaan riippumattomia.

## Lukeminen ja siirtyminen

| Toiminto | Näppäinoikotie |
| --- | --- |
| Avaa tiedostoja | `⌘O` |
| Selaa kansiota | `⇧⌘O` |
| Etsi kansion tiedostojen nimistä ja sisällöstä | `⇧⌘F` |

![Leafglidessa näkyy tähtihavaintoja, dokumentin jäsennys, taulukko ja Swift-koodia](reading.png)

[kuvassa näkyviä kiinankielisiä tähtihavaintoja](山间观星笔记.md)

Vaihda lukunäkymän ja Markdown-lähteen välillä painamalla `⌘/`. Lue väritettyä koodia, alaviitteitä, kaavoja ja Mermaid-kaavioita. Vieritä leveitä taulukoita sivuttain ja kopioi yksittäisiä soluja tai kokonaisia taulukoita.

Avaa ulkoinen editori painamalla `⇧⌘E`. Kun tallennat, Leafglide lataa dokumentin uudelleen ja yrittää palauttaa lukukohdan.

Paina `⌘,` ja valitse **Yleiset → Kieli**. Avaa valitun kielen opas kohdasta **Ohje → Käyttöopas**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** Appi lataa suuret UTF-8-tiedostot osissa tarpeen mukaan. Myös rivimäärälle ja sisäkkäisten rakenteiden syvyydelle on rajat. Pikakatselu lataa suuria tiedostoja tarpeen mukaan ja arvioi vierityskohdan. Taulukoiden ja koodin asettelu voi vaihdella osien rajakohdissa. Kaavat ja Mermaid-kaaviot näytetään mahdollisuuksien mukaan valmiiksi piirrettyinä.

## Homebrew · Päivitys

- **Päivitys** · `brew update` → `brew upgrade --cask leafglide`
- **Hallitse DMG-tiedostosta asennettua identtistä kopiota Homebrew’lla** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Kääntäminen lähdekoodista

Asenna täysi Xcode, Node.js, npm ja Python 3. Ensimmäinen käännös lataa [Swiftin](../Package.resolved) ja [npm:n](../package-lock.json) riippuvuudet verkosta.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Palaute ja lisenssi

Kun [ilmoitat ongelmasta](https://github.com/haoqiangyu/Leafglide/issues), kerro macOS-versio, prosessorin tyyppi ja ongelman toistovaiheet. Poista esimerkeistä henkilökohtaiset tiedostopolut, kirjautumistiedot ja yksityinen sisältö.

Leafgliden lisenssi on [GNU GPL v3.0 only](../LICENSE). Katso [lähdekoodi- ja lisenssitiedot](../COPYING.md) sekä [kolmansien osapuolten lisenssit](../Resources/ThirdParty.json).
