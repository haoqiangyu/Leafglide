<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Lisez vos fichiers Markdown sur Mac et appuyez sur Espace pour les prévisualiser dans le Finder.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Télécharger pour macOS</strong></a> ·
  <a href="../Resources/fr.lproj/Guide.md">Guide d’utilisation</a> ·
  <a href="../README.md">Autres langues</a>
</p>

![Notes d’astronomie dans Leafglide avec plan, tableau et code Swift](reading.png)

Leafglide est un lecteur Markdown natif pour macOS 14 ou version ultérieure. Ouvrez vos fichiers locaux en lecture seule, sans compte ni importation. Le même programme d’installation convient aux Mac à puce Apple et aux Mac Intel.

## Premiers pas

1. Ouvrez le DMG, glissez Leafglide dans Applications et lancez l’app une première fois depuis ce dossier.
2. Appuyez sur **⌘O** pour ouvrir des fichiers ou sur **⇧⌘O** pour parcourir un dossier. Essayez les [notes de la capture d’écran](山间观星笔记.md).
3. Pour changer de langue, faites **⌘,** puis choisissez **Général → Langue**. Retrouvez le guide dans **Aide → Guide d’utilisation**.
4. Dans **Leafglide → App par défaut et Coup d’œil…**, choisissez l’app à ouvrir par double-clic et configurez séparément l’extension d’aperçu du Finder.

## Lecture et recherche

- Accédez à une section depuis le plan, lancez une recherche avec **⌘F** puis revenez avec **⌘[**. Si aucun dossier n’est ouvert, **Fichiers** affiche les documents de la fenêtre. Leafglide quitte à la fermeture de la dernière fenêtre.
- Passez du texte mis en page au code source avec **⌘/**. Consultez les notes, formules et diagrammes Mermaid. Faites défiler les tableaux larges et copiez une cellule ou tout le tableau.
- Ouvrez le fichier dans votre éditeur avec **⇧⌘E**. Lorsque vous enregistrez, Leafglide actualise le document et tente de retrouver votre position. Vous pouvez effacer l’historique local dans les réglages.

L’app lit les fichiers UTF-8 jusqu’à 32 Mio. Un grand nombre de lignes ou de niveaux d’imbrication peut dépasser ses capacités. Coup d’œil charge les gros fichiers à la demande, estime la position de défilement et affiche le code des formules et diagrammes. La mise en page des tableaux et blocs de code peut varier entre deux parties.

## Compiler depuis les sources

Installez la version complète de Xcode, Node.js, npm et Python 3. La première compilation télécharge les dépendances [Swift](../Package.resolved) et [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Le script crée une app signée localement pour votre Mac. Utilisez `LEAF_UNIVERSAL=1 Scripts/build.sh` pour les deux architectures. Vérifiez le paquet avec `python3 -B Scripts/verify_bundle.py dist/Leafglide.app` et lancez les tests avec `Scripts/test.sh`.

## Assistance et licence

Pour [signaler un problème](https://github.com/haoqiangyu/Leafglide/issues), précisez votre version de macOS, votre processeur et les étapes pour reproduire le problème. Retirez les données privées de tout exemple joint.

Leafglide est distribué sous [GNU GPL v3.0 uniquement](../LICENSE). Consultez les [conditions de licence](../COPYING.md) et les [licences des composants et polices](../Resources/ThirdParty.json).
