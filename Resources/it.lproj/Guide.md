# Guida utente di Leafglide

Premi **⌘O** per aprire uno o più file. Puoi anche trascinare documenti Markdown, file TXT o cartelle nella finestra. Leafglide apre gli originali in sola lettura.

## Orientarsi nel documento

Nella barra laterale, **Indice** elenca i titoli del documento. Quando comprimi una sezione, il titolo resta evidenziato mentre leggi le sottosezioni. **File** mostra i documenti aperti nella finestra, anche se ne hai aperto uno solo. Quando apri una cartella, vedrai il suo contenuto nello stesso punto.

- **⌥⌘J** seleziona la sezione attuale nell’indice. Scorri i titoli con ↑ e ↓. Usa ← per comprimere o salire di livello e → per espandere o scendere. Premi Invio o la barra spaziatrice per passare al titolo oppure Esc per tornare al testo senza spostarti.
- **⌘J** apre la ricerca nell’indice. Premi **⌘L**, digita il numero di riga e premi Invio per passare a quella riga del sorgente.
- **⌘[** torna alla posizione precedente e **⌘]** va avanti. Usa **⌘Y** per cercare un file, un titolo o un brano nella cronologia del pannello.

Per confrontare due passaggi, tieni premuto ⌘ mentre fai clic su un link interno o a un altro file Markdown locale. La destinazione si apre nel pannello accanto. Chiudilo con **⌘W** per tornare al passaggio precedente. I link web si aprono nel browser. Fai clic sul richiamo di una nota per leggerla e sul numero della nota per tornare al testo.

## Cartelle e pannelli

Apri una cartella con **⇧⌘O** e premi **⇧⌘F** per aprire la ricerca nei nomi dei file e nel testo, anche nelle sottocartelle. Le corrispondenze esatte vengono prima. Usa ↑ e ↓ per scegliere e Invio per aprire. Esc chiude la finestra di ricerca. L’elenco mostra fino a 10.000 elementi. Se mancano modifiche, usa il pulsante di aggiornamento. **… → Chiudi cartella** mantiene aperti i pannelli.

L’albero nasconde le cartelle senza file Markdown visibili. Fai clic su un file per aprirlo in un pannello dedicato. Se è già aperto, passi al suo pannello. Una freccia indica i documenti esterni alla cartella.

Quando apri più file insieme, appare per primo l’ultimo. Gli altri vengono caricati quando selezioni i rispettivi pannelli. Se trascini più cartelle, nella finestra si apre solo l’ultima.

| Azione | Scorciatoia |
| --- | --- |
| Cercare pannelli per nome o percorso | ⌘P |
| Pannello precedente o successivo | ⇧⌘[ o ⇧⌘] |
| Cercare file recenti | ⌥⌘O |
| Riaprire l’ultimo pannello chiuso | ⇧⌘T |
| Chiudere il pannello o la finestra | ⌘W o ⇧⌘W |

Leafglide si chiude quando chiudi l’ultima finestra di lettura. Con la finestra aperta e la cronologia attiva puoi recuperare fino a dieci pannelli chiusi. Cancellando l’elenco dei file recenti svuoti anche questo elenco temporaneo.

**⌘N** Nuova finestra · **⌘T** Nuovo pannello · **⇧⌘O** Apri cartella

**Impostazioni di lettura → Generali → Apri cartella**　Chiedi ogni volta / Finestra attuale / Nuova finestra

## Lettura e ricerca

Premi **⌘F** per cercare o **⌘E** per cercare il testo selezionato. Con **Aa** distingui maiuscole e minuscole. Passa tra i risultati con **⌘G** e **⇧⌘G**. Usa ↑ e ↓ per scorrerle, Invio per tornare al testo ed Esc per chiudere la ricerca.

Con una cartella aperta, **⇧⌘F** cerca nei nomi e nel testo dei documenti Markdown della cartella e delle sottocartelle. Altrimenti cerca nei nomi e nel testo di tutti i documenti aperti in tutte le finestre.

Nel lettore cerca “Equazione” o “diagramma” per trovare formule e diagrammi. La ricerca include il testo alternativo delle immagini. Per trovare un URL, una variabile o un marcatore Markdown, passa al sorgente con **⌘/**. Il numero di corrispondenze può variare tra le due viste.

In **⌘, → Lettura** regola il font, l’interlinea, la larghezza del testo e l’aspetto. Usa **⌘+** e **⌘−** per cambiare la dimensione e **⌘0** per ripristinarla. In VoiceOver, il rotore permette di passare tra titoli, link, immagini e tabelle. **Intero documento** consente di selezionare anche il testo fuori dallo schermo.

## Copiare e modificare

Fai doppio clic per selezionare una parola o triplo clic per un paragrafo. **⌘A** e **⌘C** copiano il testo di lettura. Per conservare la sintassi Markdown, scegli **Modifica → Copia Markdown originale**.

- Nelle tabelle larghe scorri orizzontalmente o premi **⌥←** e **⌥→**. Copia una cella o una riga dal menu contestuale. **Copia tabella** offre Markdown e TSV per Excel o Numbers.
- Fai clic su una formula per copiare il TeX. Con il tasto destro puoi ingrandirla o vedere il sorgente. Fai clic su un diagramma per ingrandirlo. Se il disegno non riesce, controlla il sorgente Mermaid.
- Fai clic su un’immagine per aprirla, doppio clic per ingrandirla e trascinala per spostarla. **⌘9** la adatta alla finestra ed Esc chiude l’anteprima.

Premi **⇧⌘E** per scegliere un editor esterno. Puoi salvare la scelta o cambiarla in **Impostazioni di lettura → Generali**. Quando salvi il file, Leafglide cerca di mantenere la posizione. Puoi copiare il testo selezionato prima dell’aggiornamento. Premi Esc per annullare la selezione o scegli **Aggiorna ora**. **⌥⌘R** mostra le modifiche recenti e permette di passare al sorgente interessato.

Per leggere un documento in continua crescita, premi **⌥⌘L**. Il lettore va in fondo e segue i nuovi contenuti. Scorrere verso l’alto o passare a un’altra sezione mette in pausa questa funzione. Premi di nuovo la scorciatoia per riprendere.

## Lingua, cronologia e accessi

Riapri questa guida con **Aiuto → Guida utente**. Scegli **⌘, → Generali → Lingua** per cambiare lingua o usare quella del sistema.

In **Avvio e cronologia** puoi ripristinare finestre e pannelli all’avvio, mostrare la pagina iniziale mantenendo le posizioni o disattivare la cronologia. Dopo la conferma, l’ultima opzione cancella l’elenco dei file recenti, le posizioni di lettura, le sessioni e i pannelli chiusi. I file originali restano intatti. Per riordinare la pagina iniziale, **Cancella elenco** mantiene le posizioni.

Il caricamento di immagini remote via HTTPS è disattivato di default. Quando le carichi, il server riceve il tuo indirizzo di rete. Per link e immagini locali, autorizza solo la cartella necessaria. **Generali → Revoca accesso alle cartelle** chiude gli alberi delle cartelle e lascia aperti i documenti.

In “Scegli siti…” puoi consentire le immagini per questo documento oppure rendere attendibile un sito HTTPS. Gestisci l’elenco nelle impostazioni generali. HTTP non è cifrato. Consentilo manualmente solo per questo documento.

Se sposti un file, scegli **Individua…** e specifica la nuova posizione. Se vedi ancora l’ultima versione leggibile, usa **Copia sorgente** per recuperarla finché rimane in memoria. L’app carica i file UTF-8 di grandi dimensioni a sezioni, su richiesta. Per documenti molto complessi, prova a dividerli in più file.

Scegli **Salva con nome…** per salvare una copia dell’ultima versione leggibile.

## Segnalibri e note

Premi **⌘D** per aggiungere o rimuovere un segnalibro. Seleziona il testo, scrivi una nota con **⇧⌘N** e salvala con **↩**. In Segni (**⌥⌘3**) puoi cercare in un file o in tutti, nascondere i segni ed esportarli in Markdown. Percorsi, estratti e note restano sul Mac anche dopo aver cancellato la cronologia. Il file originale resta invariato. Se il testo cambia, puoi ricollegare i segni scollegati.

**⇧↩** · A capo

Quando selezioni del testo, puoi usare la barra per aggiungere una nota, copiare il testo o aggiungere o rimuovere un segnalibro. Per nasconderla, disattiva **Mostra la barra quando selezioni il testo** in **Impostazioni di lettura**.

Fai clic sul testo sottolineato con una linea tratteggiata per leggere la nota. I link si aprono come sempre. Fai clic con il tasto destro e scegli Mostra nota. Dopo una modifica a un file di grandi dimensioni, la ricerca dei brani spostati riprende quando smetti di scorrere.

## Visualizzazione rapida nel Finder

In **Leafglide → App predefinita e visualizzazione rapida…** scegli **Imposta come predefinita** per aprire i file Markdown con Leafglide. In **Impostazioni per estensione** puoi scegliere un’altra app per ciascun gruppo di estensioni.

Il suggerimento nella pagina iniziale appare solo se un’altra app apre i file `.md` per impostazione predefinita. Fai clic su **Configura…** nel suggerimento della pagina iniziale per impostare l’app predefinita e la visualizzazione rapida. Se chiudi il suggerimento, riapparirà dopo una settimana. Se lo chiudi una seconda volta, non apparirà più. Puoi sempre accedere alle impostazioni dal menu **Leafglide**.

Fai clic su **Imposta la vista rapida…** e attiva Leafglide in Visualizzazione rapida. Nel Finder seleziona un file e premi la barra spaziatrice. L’anteprima usa la lingua del sistema ed è indipendente dall’app predefinita. Se ci sono più estensioni compatibili, macOS può sceglierne un’altra.

L’anteprima mostra il sorgente di formule e diagrammi e fino a cinque miniature locali. I file grandi vengono caricati a sezioni. La posizione di scorrimento è approssimativa e alcune tabelle o blocchi di codice possono avere un aspetto diverso. Apri il file in Leafglide per vedere l’impaginazione completa.
