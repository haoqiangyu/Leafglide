<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Leggi Markdown sul Mac e premi la barra spaziatrice nel Finder per un’anteprima.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Scarica per macOS</strong></a> ·
  <a href="../Resources/it.lproj/Guide.md">Guida utente</a> ·
  <a href="../README.md">Altre lingue</a>
</p>

![Note di astronomia in Leafglide con indice, tabella e codice Swift](reading.png)

Leafglide è un lettore Markdown nativo per macOS 14 e versioni successive. Apre i file locali in sola lettura, senza account né importazioni. Lo stesso pacchetto funziona sui Mac con chip Apple e sui Mac Intel.

## Primi passi

1. Apri il DMG, trascina Leafglide in Applicazioni e avvialo una volta da lì.
2. Premi **⌘O** per aprire uno o più file o **⇧⌘O** per esplorare una cartella. Prova le [note dell’immagine](山间观星笔记.md).
3. Per cambiare lingua, premi **⌘,** e scegli **Generali → Lingua**. Trovi il manuale in **Aiuto → Guida utente**.
4. In **Leafglide → App predefinita e visualizzazione rapida…** puoi configurare separatamente l’app che apre i file con un doppio clic e l’estensione di anteprima del Finder.

## Lettura e ricerca

- Passa a una sezione dall’indice, cerca con **⌘F** e torna indietro con **⌘[**. Se non hai aperto una cartella, **File** mostra i documenti della finestra. Leafglide si chiude quando chiudi l’ultimo documento.
- Alterna il testo formattato e il sorgente con **⌘/**. Consulta note, formule e diagrammi Mermaid. Scorri le tabelle larghe in orizzontale e copia singole celle o intere tabelle.
- Apri il file nel tuo editor con **⇧⌘E**. Quando salvi, Leafglide ricarica il documento e prova a mantenere la posizione di lettura. Puoi cancellare la cronologia locale nelle impostazioni.

L’app supporta file UTF-8 fino a 32 MiB. Troppe righe o livelli di annidamento possono superare i limiti di elaborazione. La visualizzazione rapida carica i file grandi a sezioni, stima la posizione di scorrimento e mostra il sorgente di formule e diagrammi. La resa delle tabelle e dei blocchi di codice può variare tra sezioni.

## Compilare dai sorgenti

Servono Xcode completo, Node.js, npm e Python 3. La prima compilazione scarica le dipendenze [Swift](../Package.resolved) e [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Lo script genera un’app firmata localmente per il tuo Mac. Per compilare per entrambe le architetture usa `LEAF_UNIVERSAL=1 Scripts/build.sh`. Verifica il pacchetto con `python3 -B Scripts/verify_bundle.py dist/Leafglide.app` ed esegui i test con `Scripts/test.sh`.

## Assistenza e licenza

Per [segnalare un problema](https://github.com/haoqiangyu/Leafglide/issues), indica la versione di macOS, il processore e i passaggi per riprodurlo. Rimuovi i dati privati dagli esempi.

Leafglide è distribuito esclusivamente con [licenza GNU GPL v3.0](../LICENSE). Consulta le [condizioni di licenza](../COPYING.md) e le [licenze dei componenti e dei font](../Resources/ThirdParty.json).
