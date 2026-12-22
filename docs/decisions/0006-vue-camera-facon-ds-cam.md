# 0006 — Vue d'une caméra façon DS cam

**Statut** : Décidé (22 décembre 2026). Remplace l'écran 3 « Plein écran direct » de `docs/maquettes.html`.

## Contexte

L'utilisateur trouvait l'interface incohérente avec DS cam de Synology. Dans DS cam, toucher une caméra du direct ouvre un seul écran pour cette caméra : vidéo, commandes et chronologie. L'application ouvrait un plein écran séparé, sans chronologie, et la chronologie montrait la bande « toutes les caméras » au-dessus de celle de la caméra. Conception : `docs/superpowers/specs/2026-12-22-vue-camera-ds-cam-design.md`.

## Décision

1. **Toucher une caméra dans le Direct ouvre sa chronologie, sur le direct**, par-dessus la grille ; retour → la grille, qui reprend son rafraîchissement.
2. **Toutes les caméras visibles** (ordre et masquées des réglages) y sont à un glissement de doigt, même hors du groupe affiché, pour que la bande « toutes les caméras » et les passages de toutes les caméras restent cohérents.
3. **Une caméra qui n'enregistre pas** s'ouvre quand même : direct et outils, avec « Cette caméra n'enregistre pas : direct seulement » à la place des bandes.
4. **Bande de la caméra en haut**, bande « toutes les caméras » en dessous.
5. **Barre d'outils sous la vidéo** : en direct Photo, Son, Parler, Orienter, Qualité, Plein écran ; en enregistrement Photo, Extrait, Vitesse, Plein écran. Chaque bouton suit les capacités lues et les réglages (décision 0002).
6. **Orienter** : le pavé prend la place des bandes tant qu'il est ouvert.
7. **Plein écran** par le bouton, ou en tournant un téléphone Android ; un toucher affiche les commandes par-dessus. Tablettes et Windows gardent la disposition en paysage.
8. **Qualité** : réglage existant ; en « auto », flux léger dans la vue, principal en plein écran ; jamais changée pendant « Parler » ni après un choix à la main.
9. **L'ancien plein écran est supprimé.** L'onglet Chronologie reste, avec les mêmes outils.

## Conséquences

- Un seul écran à maintenir pour une caméra ; la logique du direct est dans `LiveController`, partagé.
- Parler et Orienter sont dans la chronologie : un seul toucher depuis la grille, comme avant.
