# Guide d’utilisation de Leafglide

Appuyez sur **⌘O** pour ouvrir un ou plusieurs fichiers. Vous pouvez aussi déposer des documents Markdown, des fichiers TXT ou des dossiers dans la fenêtre. Leafglide ouvre les originaux en lecture seule.

## Se repérer dans un document

Dans la barre latérale, **Plan** affiche les titres du document. Si vous repliez une section, son titre reste en surbrillance pendant la lecture des sous-sections. **Fichiers** affiche les documents ouverts dans la fenêtre, même s’il n’y en a qu’un. Lorsque vous ouvrez un dossier, son arborescence apparaît au même endroit.

- **⌥⌘J** sélectionne la section en cours dans le plan. Parcourez les titres avec ↑ et ↓. Utilisez ← pour replier une section ou remonter d’un niveau et → pour la déplier ou descendre d’un niveau. Appuyez sur Retour ou Espace pour atteindre le titre, ou sur Échap pour revenir au texte sans changer de position.
- **⌘J** ouvre la recherche dans le plan. Pour accéder à une ligne du code source, appuyez sur **⌘L**, saisissez son numéro et appuyez sur Retour.
- **⌘[** revient à la position précédente et **⌘]** avance. Avec **⌘Y**, recherchez un fichier, un titre ou un passage dans l’historique de navigation de l’onglet.

Pour comparer deux passages, cliquez sur un lien interne ou un lien vers un fichier Markdown local en maintenant ⌘ enfoncée. La cible s’ouvre dans l’onglet voisin. Fermez-le avec **⌘W** pour revenir au passage précédent. Les liens web s’ouvrent dans le navigateur. Cliquez sur un appel de note pour lire la note de bas de page, puis sur son numéro pour revenir au texte.

## Dossiers et onglets

Ouvrez un dossier avec **⇧⌘O** et faites **⇧⌘F** pour ouvrir la recherche dans les noms de fichiers et le texte de toute l’arborescence. Les correspondances exactes viennent en tête. Utilisez ↑ et ↓ pour choisir, puis Retour pour ouvrir. Échap ferme la fenêtre de recherche. La liste contient jusqu’à 10 000 éléments. Si des changements manquent, cliquez sur le bouton d’actualisation. **… → Fermer le dossier** conserve les onglets ouverts.

L’arborescence masque les dossiers sans fichier Markdown visible. Cliquez sur un fichier pour l’ouvrir dans son propre onglet. S’il est déjà ouvert, vous revenez à son onglet. Une flèche signale les documents hors du dossier.

Si vous ouvrez plusieurs documents à la fois, le dernier s’affiche en premier. Les autres se chargent lorsque vous sélectionnez leur onglet. Si vous déposez plusieurs dossiers, seul le dernier s’ouvre dans cette fenêtre.

| Action | Raccourci |
| --- | --- |
| Chercher un onglet par nom ou chemin | ⌘P |
| Onglet précédent ou suivant | ⇧⌘[ ou ⇧⌘] |
| Rechercher des fichiers récents | ⌥⌘O |
| Rouvrir le dernier onglet fermé | ⇧⌘T |
| Fermer l’onglet ou la fenêtre | ⌘W ou ⇧⌘W |

Leafglide quitte à la fermeture de la dernière fenêtre de lecture. Tant que la fenêtre reste ouverte et que l’historique est activé, vous pouvez récupérer jusqu’à dix onglets fermés. Effacer la liste des fichiers récents vide aussi cette liste temporaire.

**⌘N** Nouvelle fenêtre · **⌘T** Nouvel onglet · **⇧⌘O** Ouvrir un dossier

**Réglages de lecture → Général → Ouvrir un dossier**　Toujours demander / Fenêtre actuelle / Nouvelle fenêtre

## Lire et rechercher

Faites **⌘F** pour ouvrir la recherche ou **⌘E** pour rechercher le texte sélectionné. Cliquez sur **Aa** pour respecter la casse. Parcourez les résultats avec **⌘G** et **⇧⌘G**. Utilisez ↑ et ↓ pour les parcourir, Retour pour revenir au texte et Échap pour fermer la recherche.

Si un dossier est ouvert, **⇧⌘F** recherche dans les noms et le texte des documents Markdown du dossier et de ses sous-dossiers. Sinon, la recherche porte sur les noms et le texte des documents ouverts dans toutes les fenêtres.

Dans le lecteur, cherchez « Équation » ou « diagramme » pour repérer les formules et les diagrammes. La recherche porte aussi sur le texte alternatif des images. Pour rechercher une URL, une variable ou une balise Markdown, passez au code source avec **⌘/**. Le nombre de résultats peut varier selon la vue.

Dans **⌘, → Lecture**, réglez la police, l’interligne, la largeur et l’apparence. Utilisez **⌘+** et **⌘−** pour modifier la taille et **⌘0** pour la rétablir. Dans VoiceOver, le rotor permet de parcourir les titres, liens, images et tableaux. **Document entier** donne accès au texte hors écran.

## Copier et modifier

Double-cliquez pour sélectionner un mot ou triple-cliquez pour sélectionner un paragraphe. **⌘A** puis **⌘C** copient le texte mis en page. Pour conserver les balises, choisissez **Édition → Copier le Markdown original**.

- Dans les tableaux larges, faites défiler horizontalement ou utilisez **⌥←** et **⌥→**. Copiez une cellule ou une ligne depuis le menu contextuel. **Copier le tableau** propose les formats Markdown et TSV pour Excel ou Numbers.
- Cliquez sur une formule pour copier son code TeX. Un clic droit permet de l’agrandir ou de consulter son code. Cliquez sur un diagramme pour l’agrandir. Si le rendu échoue, consultez le code Mermaid.
- Cliquez sur une image pour l’ouvrir, double-cliquez pour zoomer et faites-la glisser pour la déplacer. **⌘9** l’adapte à la fenêtre et Échap ferme l’aperçu.

Faites **⇧⌘E** pour choisir un éditeur externe. Vous pouvez mémoriser ce choix ou le modifier dans **Réglages de lecture → Général**. Lorsque vous enregistrez, Leafglide tente de garder votre position. Si du texte est sélectionné, vous pouvez le copier avant l’actualisation. Appuyez sur Échap pour le désélectionner ou choisissez **Actualiser maintenant** pour voir la nouvelle version. **⌥⌘R** affiche les dernières modifications et donne accès au code concerné.

Pour lire un document qui s’allonge, faites **⌥⌘L**. Le lecteur va à la fin et suit les ajouts. Remonter dans le texte ou aller à une autre section suspend le suivi. Refaites le raccourci pour le reprendre.

## Langue, historique et accès

Retrouvez ce guide dans **Aide → Guide d’utilisation**. Choisissez **⌘, → Général → Langue** pour changer la langue de l’app ou suivre celle du système.

Dans **Démarrage et historique**, choisissez de restaurer les fenêtres et onglets, d’afficher la page d’accueil en gardant vos positions ou de désactiver l’historique. Cette dernière option efface après confirmation la liste des fichiers récents, les positions, les sessions et les onglets fermés. Vos fichiers restent intacts. Pour alléger simplement la page d’accueil, **Vider la liste** garde les positions de lecture.

Les images distantes en HTTPS sont désactivées par défaut. Leur chargement communique votre adresse réseau au serveur. Pour les images et liens locaux, autorisez uniquement le dossier nécessaire. **Général → Oublier les accès aux dossiers** ferme les arborescences tout en gardant les documents ouverts.

Dans « Choisir les sites… », autorisez les images pour ce document ou approuvez un site HTTPS pour tous les documents. Gérez la liste dans les réglages généraux. HTTP n’est pas chiffré. Autorisez-le manuellement pour ce document uniquement.

Si un fichier a été déplacé, choisissez **Localiser…** et indiquez son nouvel emplacement. Si la dernière version lisible est encore affichée, utilisez **Copier le code source** pour la récupérer tant qu’elle est en mémoire. L’app charge les gros fichiers UTF-8 par sections à la demande. Pour les documents très complexes, essayez de les diviser en plusieurs fichiers.

Choisissez **Enregistrer sous…** pour enregistrer une copie de la dernière version lisible.

## Signets et notes

**⌘D** ajoute ou retire un signet. Sélectionnez du texte, écrivez une note avec **⇧⌘N** et enregistrez-la avec **↩**. Dans Repères (**⌥⌘3**), recherchez dans un ou tous les fichiers, masquez les repères ou exportez-les en Markdown. Les chemins, extraits et notes restent sur ce Mac après effacement de l’historique. Le fichier original reste intact. Si le texte change, réassociez les repères sans lien.

**⇧↩** · Nouvelle ligne

Lorsque vous sélectionnez du texte, la barre d’outils permet d’ajouter une note, de copier le texte ou d’ajouter ou retirer un signet. Pour la masquer, désactivez **Afficher la barre d’outils à la sélection de texte** dans **Réglages de lecture**.

Cliquez sur le texte souligné en pointillés pour lire la note. Les liens gardent leur action habituelle. Faites un clic droit et choisissez « Afficher la note ». Après modification d’un gros fichier, la recherche des passages déplacés reprend quand le défilement s’arrête.

## Coup d’œil dans le Finder

Dans **Leafglide → App par défaut et Coup d’œil…**, choisissez **Définir par défaut** pour ouvrir les fichiers Markdown avec Leafglide. Dans **Réglages par extension**, vous pouvez choisir une autre app pour chaque groupe d’extensions.

Le message de la page d’accueil s’affiche uniquement si une autre app ouvre les fichiers `.md` par défaut. Cliquez sur **Configurer…** dans le message de la page d’accueil pour régler l’app par défaut et Coup d’œil. Si vous fermez ce message, il réapparaîtra après une semaine. Fermez-le une seconde fois pour le masquer définitivement. Les réglages restent accessibles dans le menu **Leafglide**.

Cliquez sur **Réglages de Coup d’œil…** et activez Leafglide dans Coup d’œil. Dans le Finder, sélectionnez un fichier et appuyez sur Espace. L’aperçu suit la langue du système et fonctionne indépendamment de l’app par défaut. Si plusieurs extensions sont compatibles, macOS peut en choisir une autre.

L’aperçu affiche le code des formules et diagrammes ainsi que cinq vignettes locales au maximum. Les gros fichiers sont chargés par parties. La position de défilement est approximative et certains tableaux ou blocs de code peuvent s’afficher différemment. Ouvrez le fichier dans Leafglide pour retrouver la mise en page complète.
