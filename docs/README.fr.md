# Leafglide

Lisez vos fichiers Markdown sur Mac et appuyez sur Espace pour les prévisualiser dans le Finder.

[Site web](https://leafglide.app/fr/) · [Télécharger pour macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Guide d’utilisation](../Resources/fr.lproj/Guide.md) · [Autres langues](../README.md#languages)

## Installation

Leafglide est un lecteur Markdown natif pour macOS 14 ou version ultérieure. Ouvrez vos fichiers locaux en lecture seule, sans compte ni importation. Le même programme d’installation convient aux Mac à puce Apple et aux Mac Intel.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Ouvrez le DMG, glissez Leafglide dans Applications et lancez l’app une première fois depuis ce dossier.

Dans **Leafglide → App par défaut et Coup d’œil…**, choisissez l’app à ouvrir par double-clic et configurez séparément l’extension d’aperçu du Finder.

## Lecture et recherche

| Action | Raccourci |
| --- | --- |
| Ouvrir des fichiers | `⌘O` |
| Parcourir un dossier | `⇧⌘O` |
| Rechercher dans les noms et le contenu des fichiers du dossier | `⇧⌘F` |

![Notes d’astronomie dans Leafglide avec plan, tableau et code Swift](reading.png)

[notes de la capture d’écran](山间观星笔记.md)

Passez du texte mis en page au code source avec `⌘/`. Consultez les notes, formules et diagrammes Mermaid. Faites défiler les tableaux larges et copiez une cellule ou tout le tableau.

Ouvrez le fichier dans votre éditeur avec `⇧⌘E`. Lorsque vous enregistrez, Leafglide actualise le document et tente de retrouver votre position. Vous pouvez effacer l’historique local dans les réglages.

Pour changer de langue, faites `⌘,` puis choisissez **Général → Langue**. Retrouvez le guide dans **Aide → Guide d’utilisation**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** L’app charge les gros fichiers UTF-8 par sections à la demande. Un grand nombre de lignes ou de niveaux d’imbrication peut dépasser ses capacités. Coup d’œil charge les gros fichiers à la demande, estime la position de défilement et affiche les formules et les diagrammes Mermaid mis en forme lorsque c’est possible. La mise en page des tableaux et blocs de code peut varier entre deux parties.

## Homebrew · Mise à jour

- **Mise à jour** · `brew update` → `brew upgrade --cask leafglide`
- **Gérer avec Homebrew une copie identique installée depuis le DMG** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Compiler depuis les sources

Installez la version complète de Xcode, Node.js, npm et Python 3. La première compilation télécharge les dépendances [Swift](../Package.resolved) et [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Assistance et licence

Pour [signaler un problème](https://github.com/haoqiangyu/Leafglide/issues), précisez votre version de macOS, votre processeur et les étapes pour reproduire le problème. Retirez les données privées de tout exemple joint.

Leafglide est distribué sous [GNU GPL v3.0 uniquement](../LICENSE). Consultez les [conditions de licence](../COPYING.md) et les [licences des composants et polices](../Resources/ThirdParty.json).
