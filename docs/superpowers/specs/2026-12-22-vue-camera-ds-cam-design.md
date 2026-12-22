# Vue d'une caméra façon DS cam — conception

Date : 22/12/2026. Statut : à valider par l'utilisateur.

## Intention

L'utilisateur trouve l'interface incohérente avec DS cam. Dans DS cam, toucher une
caméra du direct ouvre **un seul écran** pour cette caméra : vidéo, commandes et
chronologie. Aujourd'hui, l'application ouvre un plein écran séparé
(`CameraFullScreen`), sans chronologie. De plus, la chronologie montre la bande
« toutes les caméras » en haut et la bande de la caméra en dessous ; l'utilisateur veut
l'inverse.

Demandes de l'utilisateur :

1. Dans le Direct, toucher une caméra ouvre la chronologie de cette caméra.
2. Dans la chronologie, la bande de la caméra passe en premier, la bande générale en
   dessous.
3. Tout ce que faisait le plein écran est ramené dans la chronologie, comme DS cam
   (choix A, le 22/12).

## Objectifs

- Un seul écran « vue d'une caméra » = la chronologie, ouverte sur le direct.
- Aucune fonction perdue : Parler, PTZ, son, choix du flux, photo du direct, zoom au
  pincement, glisser d'une caméra à l'autre, plein écran.
- Bande de la caméra au-dessus, bande générale en dessous.

## Non-objectifs

- Pas de refonte des onglets Alertes et Plus, ni de la grille du Direct (sauf le geste
  du toucher).
- Pas de nouvelle fonction (widgets, visages… restent dans la feuille de route).
- Pas de changement du thème ni des couleurs.

## Anti-objectifs (échec même si ça marche)

- Perdre Parler ou le PTZ, ou les rendre plus difficiles à atteindre qu'aujourd'hui.
- Afficher Parler ou PTZ sur une caméra qui ne les permet pas (décision 0002).
- Un écran surchargé à 360 dp de large : rien ne doit déborder.
- Sous Windows, une fenêtre large qui bascule d'elle-même en vidéo seule.

## Contraintes

- Décision 0002 : chaque bouton dépend des capacités lues ; réglages existants
  respectés (`liveMode`, `talkAllowed` par caméra, `imageFallback`, qualité).
- Bilingue : tout texte dans `app_fr.arb` et `app_en.arb` ; textes existants du plein
  écran réutilisés (`liveTalk`, `liveSound…`, `liveQuality`, `livePhoto…`, `ptz…`).
- `docs/maquettes.html` (écran 3, plein écran) est validé : écrire la **décision 0006**
  « Vue d'une caméra façon DS cam » qui le remplace par la chronologie.
- `timeline_screen.dart` fait environ 1 100 lignes : ne pas y verser le code du plein
  écran ; extraire des widgets dans `features/timeline/` ou `features/live/`.
- Pas de PR empilées : chaque PR part de `main` et laisse l'application utilisable.

## Approches envisagées

- **A. Tout ramener dans la chronologie** (retenue par l'utilisateur) : Parler, PTZ et
  le reste passent dans la chronologie en direct ; le plein écran disparaît. Le plus
  fidèle à DS cam, le plus de travail.
- **B. Bouton « plein écran » dans la chronologie** vers l'écran actuel : peu de
  travail, mais deux écrans à traverser pour parler.
- **C. Appui long dans la grille** vers le plein écran actuel : rapide, mais geste
  caché.

## Conception

### 1. Ouverture depuis le Direct

- Toucher une vignette de la grille **pousse** la chronologie par-dessus la grille
  (`Navigator.push`), ouverte sur le **direct** de cette caméra. Retour → grille, qui
  reprend son rafraîchissement (même logique `_paused` qu'aujourd'hui).
- Caméras de cet écran poussé : celles de la grille affichée (groupe choisi, ordre et
  caméras masquées des réglages), dans l'ordre de la grille.
- Une caméra **sans enregistrement** s'ouvre quand même : direct et barre d'outils
  normaux, bandes et boutons de lecture remplacés par le texte existant
  `timelineNoRecordingCamera`. (Décision de Claude : ne pas laisser un toucher sans
  effet.)
- Il faut donc deux listes en paramètres de l'écran : **caméras parcourues** (glisser,
  menu) et **caméras enregistrées** (bande générale, préc./suiv. toutes caméras, cache
  des enregistrements, qui ne portent que sur les enregistrées). Glisser ou choisir une
  caméra non enregistrée pendant la lecture d'un enregistrement l'ouvre en direct avec
  le texte ci-dessus. (Décision de Claude.)
- L'onglet Chronologie reste, inchangé dans son rôle (caméras enregistrées, ouverture
  sur la première), et gagne les mêmes outils.

### 2. Ordre des bandes

- `TimelineBands` : bande de la caméra (haute, détaillée) en haut, bande « toutes les
  caméras » en dessous. Les comportements suivent la bande, pas la position : toucher
  la bande de la caméra → cette heure ; toucher la bande générale → passage le plus
  proche de toutes les caméras. Les graduations restent en bas. Commentaires et tests
  de positions mis à jour.

### 3. Barre d'outils sous la vidéo

Une rangée d'icônes juste sous la vidéo, dont le contenu suit le mode :

| Mode | Boutons, dans l'ordre |
|------|-----------------------|
| Direct | Photo · Son (si le flux en a) · Parler (si la caméra accepte le son et que le réglage le permet) · PTZ (si Frigate pilote la caméra) · Qualité (si plus d'un flux) · Plein écran |
| Enregistrement | Photo · Extrait · Vitesse · Plein écran |

- Les boutons du bas « Extrait » et « Photo » et le bouton de vitesse actuel
  disparaissent (déplacés dans la barre).
- Icônes seules avec infobulle ; Parler peut porter son libellé s'il y a la place.
  Rien ne doit déborder à 360 dp (test de largeur).
- Parler : même comportement qu'aujourd'hui (micro ouvert seulement en touchant,
  connexion vidéo refaite avec `talk: true`).
- Son coupé à l'ouverture, comme aujourd'hui (`LiveDefaults`).

### 4. PTZ

- Le bouton PTZ ouvre le pavé existant (`ptz_pad.dart`) **à la place des bandes et
  des boutons de lecture**, tant qu'il est ouvert ; le refermer les rend.
- Passer en lecture d'un enregistrement ferme le pavé.

### 5. Glisser et zoomer sur la vidéo

- Glisser horizontalement sur la vidéo passe à la caméra précédente / suivante, comme
  le plein écran actuel (`PageView` + `InteractiveViewer` : glisser seulement quand
  l'image n'est pas zoomée).
- En direct, la nouvelle caméra s'ouvre en direct. En enregistrement, elle s'ouvre à
  la même heure (comme le menu des caméras aujourd'hui).
- Pincer zoome la vidéo, en direct et en enregistrement.

### 6. Plein écran

- Machine d'état (décision de Claude) : sur Android **téléphone** (plus petit côté
  < 600 dp), passer en paysage entre en plein écran et revenir en portrait en sort ;
  le plein écran est un état de l'écran, l'orientation ne fait que le basculer à
  chaque changement (sortir par ⛶ en paysage reste possible jusqu'à la prochaine
  rotation). Tablette et Windows : la disposition paysage actuelle reste
  (`TimelineLayout.maxVideoShare`), seul ⛶ entre en plein écran. Aucune orientation
  imposée.
- Bouton ⛶ (partout) et rotation en paysage (téléphone Android) : la vidéo occupe
  tout l'écran, barres système masquées. Un toucher affiche ou masque par-dessus :
  nom de la caméra et retour, barre d'outils, boutons de lecture et bande de la
  caméra (pour glisser dans le temps).
- Sous Windows, la fenêtre large garde la disposition actuelle (vidéo limitée en
  hauteur) ; seul ⛶ passe en plein écran.
- Qualité : le réglage existant (`LiveQuality`) garde son sens. `light` → flux léger
  partout ; `auto` (défaut) → flux léger dans la vue, flux principal en plein écran ;
  `high` → flux principal partout. Le choix manuel « Qualité » l'emporte jusqu'à la
  fermeture de l'écran. Pendant Parler, aucun changement de flux automatique (la
  reconnexion couperait le micro). (Décisions de Claude.)
- En plein écran depuis l'onglet Chronologie, la barre du haut et la barre d'onglets
  de l'accueil sont masquées.

### 7. Suppression du plein écran

- `CameraFullScreen` et son code propre sont supprimés une fois tout déplacé ; les
  morceaux réutilisés (connexion vidéo, Parler, choix du flux, photo, PTZ) sont
  extraits dans des widgets ou contrôleurs partagés plutôt que copiés.
- Réglage `fullScreenLightFirst` remplacé par la règle de qualité ci-dessus.

## Découpage en PR (une à la fois, base `main`)

1. **Bandes inversées** : `timeline_bands.dart` + tests. Petite, indépendante.
2. **Outils du direct dans la chronologie** : barre d'outils, son, Parler, qualité,
   photo du direct, PTZ, glisser, zoom, plein écran. La grille ouvre encore l'ancien
   plein écran.
3. **Grille → chronologie** : toucher ouvre la chronologie poussée, caméras sans
   enregistrement, suppression de `CameraFullScreen`, décision 0006, `maquettes.html`
   (note sur l'écran 3), ROADBOOK, puis version (CHANGELOG et pubspec, numéro choisi à
   la publication).

## Laissé au constructeur

- Noms et découpage des widgets extraits, gestion d'état interne.
- Icônes exactes, dans la famille `Icons.*_rounded` déjà employée.
- Animation d'apparition des commandes en plein écran.
- Clés de traduction nouvelles si un texte manque (peu probable).
