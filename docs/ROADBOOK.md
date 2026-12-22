# Feuille de route

Une version par étape. Chaque étape se termine par une étiquette `vX.Y.Z` et une note de version (décision 0003).

## 0.0.x — Squelette

- [x] Projet Flutter Android, modules, français et anglais
- [x] Lecture des capacités du serveur et des caméras (décision 0002)
- [x] CI : analyse, tests, APK signé, version GitHub avec note sur étiquette
- [x] Clé de signature créée et secrets GitHub posés

## 0.1 — Direct, chronologie du mouvement, mises à jour

- [x] Connexion : adresse locale et distante, `POST /api/login`, jeton gardé en sécurité
- [x] Lecture des capacités au démarrage, fonctions affichées selon le serveur
- [x] Direct en grille (1, 4, 9), pages, vignettes `latest.jpg` rafraîchies seulement à l'écran
- [x] Plein écran en images : pleine résolution chaque seconde, zoom, glisser d'une caméra à l'autre
- [x] Plein écran vidéo : WebRTC go2rtc, repli en images, son si le flux en a, choix du flux
- [x] Photo depuis le plein écran : image vidéo à sa résolution, album « Frigate », partage
- [x] Chronologie : bande « toutes les caméras » et bande « caméra en lecture », tête de lecture commune, zoom 1 h / 6 h / 24 h / tout, lecture des enregistrements (HLS par relais local)
- [x] Passages de mouvement : seuil automatique par caméra, durée minimale, fusion ; boutons précédent / suivant
- [x] Calendrier de tout l'historique, saut à une date et une heure
- [x] Mise à jour depuis l'application, note de version, « Nouveautés »

## 0.2 — Liste et réglages fins

- [x] Onglet Alertes : passages de mouvement par jour, nouveaux depuis la dernière visite, ouverture dans la chronologie
- [x] Onglet Alertes : alertes et détections quand Frigate les produit (`/api/review`), marquer vu
- [x] Export d'un extrait, photo (chronologie : extrait de 2 s à 10 min, enregistré dans l'album Frigate ou partagé ; photo de l'image enregistrée)
- [x] Passage préc. et suiv. sur la caméra lue, ou sur toutes les caméras (choix gardé)
- [x] Vidéo figée ou impossible : bascule seule sur le flux suivant de la caméra (sous-flux lus par Frigate compris), puis images
- [x] Chronologie : enregistrement illisible par le téléphone (image trop grande pour son décodeur) ou figé → lecture en images enregistrées, vidéo réessayable
- [x] Direct en disposition automatique : toutes les caméras sur un écran tant qu'elles restent lisibles, vignettes à la taille de l'écran, debout ou couché (choix de disposition gardé)
- [x] Chronologie qui s'ouvre sur le direct de la caméra (flux léger d'abord) ; glisser en arrière lit l'enregistrement, bouton « Direct » pour revenir
- [x] Vitesse de lecture des enregistrements dans la chronologie (×0,5 à ×8), gardée d'une ouverture à l'autre
- [x] Réglages : ordre et caméras masquées, seuil de mouvement par caméra, flux ouvert d'abord, autres flux, taille des vignettes, lecture en images, durée et regroupement des passages (cible de précédent / suivant : choix gardé dans la chronologie)
- [x] Groupes de caméras dans le direct (créés dans les réglages, choisis en haut du direct, choix gardé)

## 0.3 — À distance et confort de lecture

- [ ] Accès distant par l'adresse externe de l'utilisateur, bascule automatique local / distant (prête dans l'application depuis 0.1 ; à confirmer sur téléphone hors du réseau local)
- [x] Alertes et détections de Frigate comme cible de préc. / suiv. dans la chronologie (bouton à côté de la caméra, choix gardé ; seulement quand Frigate en produit)
- [x] Mode de direct forcé : automatique, vidéo seulement (bouton Réessayer, jamais d'images) ou images seulement (aucune connexion vidéo), plein écran et chronologie

## 0.4 — Son et confort

- [x] Écouter et **Parler** sur toutes les caméras qui le permettent (réglage général et par caméra; plein écran, micro ouvert seulement en touchant « Parler »)
- [ ] Widgets Android
- [x] PTZ : orientation maintenue tant que le bouton est appuyé, zoom et positions enregistrées, en plein écran, seulement pour les caméras que Frigate pilote en ONVIF
- [ ] Visages, plaques, recherche : seulement quand Frigate les active
- [x] Version Windows portable (sans installation, archive zip jointe à chaque version, décision 0005)
- [x] Vue d'une caméra façon DS cam (décision 0006) : toucher une caméra du direct ouvre sa chronologie sur le direct, bande de la caméra en haut, outils sous la vidéo (photo, son, Parler, Orienter, qualité, extrait, vitesse), glisser d'une caméra à l'autre, zoom, plein écran ; ancien plein écran supprimé

## Abandonné

- Relais de notifications et mode maison (retirés le 25/11/2026 à la demande de l'utilisateur)
