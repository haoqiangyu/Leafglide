# Leafglide

Leggi Markdown sul Mac e premi la barra spaziatrice nel Finder per un’anteprima.

[Sito web](https://leafglide.app/it/) · [Scarica per macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Guida utente](../Resources/it.lproj/Guide.md) · [Altre lingue](../README.md#languages)

## Installazione

Leafglide è un lettore Markdown nativo per macOS 14 e versioni successive. Apre i file locali in sola lettura, senza account né importazioni. Lo stesso pacchetto funziona sui Mac con chip Apple e sui Mac Intel.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Apri il DMG, trascina Leafglide in Applicazioni e avvialo una volta da lì.

In **Leafglide → App predefinita e visualizzazione rapida…** puoi configurare separatamente l’app che apre i file con un doppio clic e l’estensione di anteprima del Finder.

## Lettura e ricerca

| Azione | Abbreviazione |
| --- | --- |
| Aprire file | `⌘O` |
| Esplorare una cartella | `⇧⌘O` |
| Cercare nei nomi e nei contenuti dei file della cartella | `⇧⌘F` |

![Note di astronomia in Leafglide con indice, tabella e codice Swift](reading.png)

[note dell’immagine](山间观星笔记.md)

Alterna il testo formattato e il sorgente con `⌘/`. Consulta note, formule e diagrammi Mermaid. Scorri le tabelle larghe in orizzontale e copia singole celle o intere tabelle.

Apri il file nel tuo editor con `⇧⌘E`. Quando salvi, Leafglide ricarica il documento e prova a mantenere la posizione di lettura. Puoi cancellare la cronologia locale nelle impostazioni.

Per cambiare lingua, premi `⌘,` e scegli **Generali → Lingua**. Trovi il manuale in **Aiuto → Guida utente**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** L’app carica i file UTF-8 di grandi dimensioni a sezioni, su richiesta. Troppe righe o livelli di annidamento possono superare i limiti di elaborazione. La visualizzazione rapida carica i file grandi a sezioni, stima la posizione di scorrimento e visualizza formule e diagrammi Mermaid formattati quando possibile. La resa delle tabelle e dei blocchi di codice può variare tra sezioni.

## Homebrew · Aggiornamento

- **Aggiornamento** · `brew update` → `brew upgrade --cask leafglide`
- **Gestire con Homebrew una copia identica installata dal DMG** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Compilare dai sorgenti

Servono Xcode completo, Node.js, npm e Python 3. La prima compilazione scarica le dipendenze [Swift](../Package.resolved) e [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Assistenza e licenza

Per [segnalare un problema](https://github.com/haoqiangyu/Leafglide/issues), indica la versione di macOS, il processore e i passaggi per riprodurlo. Rimuovi i dati privati dagli esempi.

Leafglide è distribuito esclusivamente con [licenza GNU GPL v3.0](../LICENSE). Consulta le [condizioni di licenza](../COPYING.md) e le [licenze dei componenti e dei font](../Resources/ThirdParty.json).
