<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Lue paikallisia Markdown-tiedostoja Macilla. Esikatsele painamalla välilyöntiä Finderissa.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Lataa macOS:lle</strong></a> ·
  <a href="../Resources/fi.lproj/Guide.md">Käyttöopas</a> ·
  <a href="../README.md">Muut kielet</a>
</p>

![Leafglidessa näkyy tähtihavaintoja, dokumentin jäsennys, taulukko ja Swift-koodia](reading.png)

Leafglide on Markdown-lukija macOS 14:lle ja sitä uudemmille versioille. Dokumentit avataan vain lukua varten. Applen sirulla ja Intel-prosessorilla varustetuissa Maceissa toimii sama asennuspaketti, joka sisältää sekä lukijan että Finderin Pikakatselu-laajennuksen.

## Alkuun

1. Avaa DMG-tiedosto, vedä Leafglide Apit-kansioon ja käynnistä se sieltä kerran.
2. Avaa tiedostoja painamalla **⌘O** tai kansio painamalla **⇧⌘O**. Kokeile [kuvassa näkyviä kiinankielisiä tähtihavaintoja](山间观星笔记.md).
3. Paina **⌘,** ja valitse **Yleiset → Kieli**. Avaa valitun kielen opas kohdasta **Ohje → Käyttöopas**.
4. Kohdasta **Leafglide → Oletusappi ja Pikakatselu…** voit valita Markdown-tiedostot avaavan apin tai siirtyä Järjestelmäasetuksiin ottamaan Pikakatselun käyttöön. Asetukset ovat toisistaan riippumattomia.

## Lukeminen ja siirtyminen

- Jos kansiota ei ole auki, **Tiedostot** näyttää tämän ikkunan avoimet dokumentit. Leafglide sulkeutuu, kun suljet viimeisen dokumentin.
- Siirry otsikkoon jäsennyksestä, etsi painamalla **⌘F** ja palaa painamalla **⌘[**. Jokainen välilehti muistaa lukukohdan.
- Vaihda lukunäkymän ja Markdown-lähteen välillä painamalla **⌘/**. Lue väritettyä koodia, alaviitteitä, kaavoja ja Mermaid-kaavioita. Vieritä leveitä taulukoita sivuttain ja kopioi yksittäisiä soluja tai kokonaisia taulukoita.
- Avaa ulkoinen editori painamalla **⇧⌘E**. Kun tallennat, Leafglide lataa dokumentin uudelleen ja yrittää palauttaa lukukohdan.
- Et tarvitse tiliä eikä tiedostoja tarvitse tuoda erikseen. Voit tyhjentää viimeaikaisten tiedostojen luettelon ja lukukohdat asetuksista.

Lukija tukee enintään 32 MiB:n UTF-8-tiedostoja. Myös rivimäärälle ja sisäkkäisten rakenteiden syvyydelle on rajat. Pikakatselu lataa suuria tiedostoja tarpeen mukaan ja arvioi vierityskohdan. Taulukoiden ja koodin asettelu voi vaihdella osien rajakohdissa. Kaavat ja kaaviot näkyvät lähdekoodina.

## Kääntäminen lähdekoodista

Asenna täysi Xcode, Node.js, npm ja Python 3. Ensimmäinen käännös lataa [Swiftin](../Package.resolved) ja [npm:n](../package-lock.json) riippuvuudet verkosta.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Oletuksena appi allekirjoitetaan paikallisesti omalle Macillesi. Seuraavilla komennoilla voit kääntää apin molemmille arkkitehtuureille, tarkistaa sen ja suorittaa testit.

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

## Palaute ja lisenssi

Kun [ilmoitat ongelmasta](https://github.com/haoqiangyu/Leafglide/issues), kerro macOS-versio, prosessorin tyyppi ja ongelman toistovaiheet. Poista esimerkeistä henkilökohtaiset tiedostopolut, kirjautumistiedot ja yksityinen sisältö.

Leafgliden lisenssi on [GNU GPL v3.0 only](../LICENSE). Katso [lähdekoodi- ja lisenssitiedot](../COPYING.md) sekä [kolmansien osapuolten lisenssit](../Resources/ThirdParty.json).
